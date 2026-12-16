package app.taketaker.audio

import android.media.AudioTrack
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`

/**
 * The playhead is read from the UI every frame; playback can end at any moment.
 * When the player thread releases the AudioTrack while the UI still holds a stale
 * non-null reference, getPlaybackHeadPosition() throws
 * "IllegalStateException: Unable to retrieve AudioTrack pointer for getPosition()".
 * position() must survive that race.
 */
class PlayerTest {
    @get:Rule val tmp = TemporaryFolder()

    /** A Player whose internal track/from state is set up as if playback had run. */
    private fun playerWith(at: AudioTrack?, from: Long): Player {
        val take = Take(tmp.newFolder("take"), channels = 2, rate = 48000)
        val p = Player(take) { emptyList() }
        Player::class.java.getDeclaredField("track").apply { isAccessible = true }.set(p, at)
        Player::class.java.getDeclaredField("from").apply { isAccessible = true }.set(p, from)
        return p
    }

    @Test
    fun `position while playing adds the playback head to the start frame`() {
        val at = mock(AudioTrack::class.java)
        `when`(at.playbackHeadPosition).thenReturn(4096)
        assertEquals(4096 + 1000L, playerWith(at, from = 1000).position())
    }

    @Test
    fun `position with no track falls back to the start frame`() {
        assertEquals(7L, playerWith(at = null, from = 7).position())
    }

    @Test
    fun `position after the track was released falls back instead of crashing`() {
        val at = mock(AudioTrack::class.java)
        // What Android does once the native AudioTrack is released.
        `when`(at.playbackHeadPosition)
            .thenThrow(IllegalStateException("Unable to retrieve AudioTrack pointer for getPosition()"))
        assertEquals(1000L, playerWith(at, from = 1000).position())
    }
}