#!/usr/bin/env bash
# Release take-taker to Google Play: build a signed AAB from the current commit.
#
# Usage:
#   KEYSTORE=/path/to/upload-keystore.jks ./release.sh
#
# The keystore passphrase is never stored anywhere: it is fetched from 1Password
# with the `op` CLI on every run, which prompts for biometrics/password to
# unlock. Configure the lookup with:
#
#   OP_SECRET      full 1Password secret reference (default op://private/take-taker upload keystore/upload keystore password)
#   KEY_ALIAS      key alias inside the keystore (default: upload)
#
# The AAB is left in app/build/outputs/bundle/release/ for manual upload via
# the Play Console.

set -euo pipefail
cd "$(dirname "$0")"

OP_SECRET="${OP_SECRET:-op://Private/take-taker on google play/password}"
KEY_ALIAS="${KEY_ALIAS:-upload}"

die() { echo "error: $*" >&2; exit 1; }

# ---- inputs ------------------------------------------------------------------

[[ -n "${KEYSTORE:-}" ]] || die "set KEYSTORE=/path/to/upload-keystore.jks"
[[ -f "$KEYSTORE" ]] || die "keystore not found: $KEYSTORE"
command -v op >/dev/null || die "1Password CLI (op) not found"

# Only release a committed, clean tree.
git diff --quiet && git diff --cached --quiet || die "working tree has uncommitted changes; commit or stash first"
BRANCH=$(git rev-parse --abbrev-ref HEAD)
echo "Releasing from branch '$BRANCH' at $(git rev-parse --short HEAD)"
read -rp "Continue? [y/N] " ans; [[ "$ans" == [yY]* ]] || die "aborted"

# ---- passphrase from 1Password (prompts on the desktop every run) -------------

PASSPHRASE=$(op read "$OP_SECRET") \
  || die "could not read '$OP_SECRET' (unlock 1Password, or set OP_SECRET to your secret reference)"
[[ -n "$PASSPHRASE" ]] || die "empty passphrase from 1Password"

# ---- signing config (gradle reads keystore.properties when present) -----------

cat > keystore.properties <<EOF
storeFile=$KEYSTORE
storePassword=$PASSPHRASE
keyAlias=$KEY_ALIAS
keyPassword=$PASSPHRASE
EOF
trap 'rm -f keystore.properties' EXIT   # never leave the passphrase on disk

# ---- build --------------------------------------------------------------------

# Pick a working JDK: the shell may export a stale JAVA_HOME (e.g. the old
# android-studio/jre that no longer exists), so verify before using it.
if [[ -x "${JAVA_HOME:-}/bin/java" ]]; then
  : # caller's JAVA_HOME is fine
elif [[ -x "$HOME/apps/android-studio/jbr/bin/java" ]]; then
  export JAVA_HOME="$HOME/apps/android-studio/jbr"
else
  die "no usable JDK: set JAVA_HOME (tried $JAVA_HOME and $HOME/apps/android-studio/jbr)"
fi
echo "Using JAVA_HOME=$JAVA_HOME"

./gradlew clean bundleRelease -x lint

AAB=app/build/outputs/bundle/release/app-release.aab
[[ -f "$AAB" ]] || die "expected $AAB was not produced"

# ---- verify the signing certificate ---------------------------------------------
# apksigner cannot verify an AAB directly (no AndroidManifest at the archive
# root); the upload cert lives in META-INF/UPLOAD.RSA instead.

EXPECTED_FP="A9:E1:D0:DC:40:42:CB:E8:40:BB:0A:03:65:3A:DF:BD:7B:E1:25:27:05:26:F0:51:A8:B9:DA:52:6B:0F:57:97" # production cert, CN=Manichord
CERT_TMP=$(mktemp -d)
trap 'rm -f keystore.properties; rm -rf "$CERT_TMP"' EXIT
unzip -o -q "$AAB" "META-INF/UPLOAD.RSA" -d "$CERT_TMP" \
  || die "could not read signing cert from $AAB (no META-INF/UPLOAD.RSA — unsigned?)"
FP=$(keytool -printcert -file "$CERT_TMP/META-INF/UPLOAD.RSA" 2>/dev/null | grep -m1 "SHA256:" | sed 's/.*SHA256: //')
[[ "$FP" == "$EXPECTED_FP" ]] \
  || die "signing cert mismatch: got $FP, expected the production cert $EXPECTED_FP"
echo "Signature OK: CN=Manichord, SHA-256 $FP (matches production upload key)"

VERSION=$(grep -oP 'versionName = "\K[^"]+' app/build.gradle.kts)
CODE=$(grep -oP 'versionCode = \K[0-9]+' app/build.gradle.kts)
echo
echo "Built $AAB (versionName $VERSION, versionCode $CODE), signed and verified."
echo "Upload via Play Console > Create new release."