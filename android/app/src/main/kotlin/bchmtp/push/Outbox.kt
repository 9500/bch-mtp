package bchmtp.push

/**
 * Decides when the watch is sent the tips.
 *
 * Only one message is under way at a time, and two never start less than
 * [minGapMs] apart: each one wakes the watch face's background service, and
 * the watch keeps what it cannot deliver in a queue. A message that fails is
 * tried again after a growing pause, unless a newer block replaces it first.
 *
 * Times are milliseconds on any clock that only moves forward.
 */
class Outbox(
    private val minGapMs: Long = 20_000,
    private val retryMs: List<Long> = listOf(15_000, 30_000, 60_000, 120_000),
) {
    /** What the watch should have, as a [Tips.key]. Null: nothing to send. */
    private var wanted: String? = null

    /** What the watch has, as far as known. */
    private var delivered: String? = null

    /** What is on its way. */
    private var sending: String? = null

    private var lastStart: Long? = null
    private var retryAt: Long? = null
    private var failures = 0

    val isSending: Boolean get() = sending != null

    /** The tips changed, or there are none to vouch for any more (null). */
    fun want(key: String?) {
        if (key == wanted) return
        wanted = key
        failures = 0
        retryAt = null
    }

    /** A watch connected: what it has is unknown, so it gets the tips again. */
    fun watchConnected() {
        delivered = null
        failures = 0
        retryAt = null
    }

    /**
     * How long from [now] until a message should start: 0 for at once, null
     * if there is nothing to send or one is under way.
     */
    fun dueIn(now: Long): Long? {
        val key = wanted ?: return null
        if (sending != null || key == delivered) return null
        var at = now
        lastStart?.let { at = maxOf(at, it + minGapMs) }
        retryAt?.let { at = maxOf(at, it) }
        return at - now
    }

    fun started(now: Long) {
        sending = wanted
        lastStart = now
    }

    /** The message under way was taken by the watch ([ok]) or was not. */
    fun finished(now: Long, ok: Boolean) {
        val key = sending ?: return
        sending = null
        if (ok) {
            delivered = key
            failures = 0
            retryAt = null
        } else {
            retryAt = now + retryMs[minOf(failures, retryMs.lastIndex)]
            failures++
        }
    }
}
