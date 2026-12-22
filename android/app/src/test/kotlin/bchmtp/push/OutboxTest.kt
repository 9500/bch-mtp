package bchmtp.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class OutboxTest {
    private val outbox = Outbox(minGapMs = 20_000, retryMs = listOf(15_000, 30_000, 60_000))

    private fun deliver(now: Long) {
        outbox.started(now)
        outbox.finished(now + 1_000, ok = true)
    }

    @Test
    fun nothingIsSentUntilThereAreTips() {
        assertNull(outbox.dueIn(0))
        outbox.want("a")
        assertEquals(0L, outbox.dueIn(0))
    }

    @Test
    fun aBlockIsSentOnce() {
        outbox.want("a")
        outbox.started(0)
        assertTrue(outbox.isSending)
        assertNull("one message at a time", outbox.dueIn(500))
        outbox.finished(1_000, ok = true)
        assertFalse(outbox.isSending)
        assertNull(outbox.dueIn(60_000))
        outbox.want("a") // the same tips again, say after the stream reconnected
        assertNull(outbox.dueIn(60_000))
    }

    @Test
    fun messagesStartAtLeastTheGapApart() {
        outbox.want("a")
        deliver(0)
        outbox.want("b")
        assertEquals(15_000L, outbox.dueIn(5_000))
        assertEquals(0L, outbox.dueIn(20_000))
        assertEquals(0L, outbox.dueIn(90_000))
    }

    @Test
    fun aBlockThatArrivesWhileSendingGoesNext() {
        outbox.want("a")
        outbox.started(0)
        outbox.want("b")
        assertNull(outbox.dueIn(1_000))
        outbox.finished(2_000, ok = true)
        assertEquals("b is still owed", 18_000L, outbox.dueIn(2_000))
    }

    @Test
    fun aFailureIsRetriedAfterAGrowingPause() {
        outbox.want("a")
        outbox.started(0)
        outbox.finished(1_000, ok = false)
        assertEquals(19_000L, outbox.dueIn(1_000)) // the gap is longer than the first pause
        outbox.started(20_000)
        outbox.finished(21_000, ok = false)
        assertEquals(30_000L, outbox.dueIn(21_000))
        outbox.started(51_000)
        outbox.finished(52_000, ok = false)
        assertEquals(60_000L, outbox.dueIn(52_000))
        outbox.started(112_000)
        outbox.finished(113_000, ok = false)
        assertEquals("the last pause repeats", 60_000L, outbox.dueIn(113_000))
        outbox.started(173_000)
        outbox.finished(174_000, ok = true)
        assertNull(outbox.dueIn(500_000))
    }

    @Test
    fun aNewBlockDoesNotWaitForTheRetryPause() {
        outbox.want("a")
        outbox.started(0)
        outbox.finished(1_000, ok = false)
        outbox.started(20_000)
        outbox.finished(21_000, ok = false)
        assertEquals(30_000L, outbox.dueIn(21_000))
        outbox.want("b")
        assertEquals("only the gap", 19_000L, outbox.dueIn(21_000))
    }

    @Test
    fun aWatchThatConnectsGetsTheTipsAgain() {
        outbox.want("a")
        deliver(0)
        assertNull(outbox.dueIn(100_000))
        outbox.watchConnected()
        assertEquals(0L, outbox.dueIn(100_000))
    }

    @Test
    fun nothingIsSentOnceTheTipsAreGone() {
        outbox.want("a")
        outbox.want(null)
        assertNull(outbox.dueIn(0))
        outbox.watchConnected()
        assertNull(outbox.dueIn(0))
    }
}
