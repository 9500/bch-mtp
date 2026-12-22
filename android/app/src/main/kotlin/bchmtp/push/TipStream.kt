package bchmtp.push

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * Holds the backend's stream of chain tips open, on a thread of its own, and
 * opens it again whenever it breaks.
 */
class TipStream(
    private val url: String,
    private val listener: Listener,
    /** Without a line for this long the connection is taken for dead. */
    private val readTimeoutMs: Int = 75_000,
    /** Pause before connecting again, by the number of failures in a row. */
    private val retryMs: List<Long> = listOf(2_000, 4_000, 8_000, 16_000, 32_000, 60_000),
) {
    /** Called on the stream's thread. */
    interface Listener {
        /** The backend sent the current tips: at the start, then at each block. */
        fun onTips(tips: Tips)

        /** The stream broke. The tips last sent can no longer be vouched for. */
        fun onDown(reason: String)
    }

    private val lock = Object()
    private var running = false
    private var skipPause = false
    private var connection: HttpURLConnection? = null
    private var thread: Thread? = null

    fun start() {
        synchronized(lock) {
            if (running) return
            running = true
        }
        thread = Thread(::run, "tip-stream").also { it.start() }
    }

    fun stop() {
        synchronized(lock) { running = false }
        reconnect()
        thread = null
    }

    /**
     * Drops the connection and opens a new one at once. For when the phone
     * moves to another network, which leaves the old connection dead without
     * saying so.
     */
    fun reconnect() {
        val open = synchronized(lock) {
            skipPause = true
            lock.notifyAll()
            connection
        }
        open?.disconnect()
    }

    private fun isRunning() = synchronized(lock) { running }

    private fun run() {
        var failures = 0
        while (isRunning()) {
            val reason = try {
                read { failures = 0 }
                "the stream ended"
            } catch (e: IOException) {
                e.message ?: e.javaClass.simpleName
            } catch (e: RuntimeException) {
                // HttpURLConnection reports some network failures this way.
                e.message ?: e.javaClass.simpleName
            }
            if (!isRunning()) break
            listener.onDown(reason)
            pause(retryMs[minOf(failures, retryMs.lastIndex)])
            failures++
        }
    }

    private fun read(onEvent: () -> Unit) {
        val open = URL(url).openConnection() as HttpURLConnection
        synchronized(lock) {
            connection = open
            skipPause = false
        }
        try {
            open.connectTimeout = 15_000
            open.readTimeout = readTimeoutMs
            open.setRequestProperty("Accept", "text/event-stream")
            if (open.responseCode != HttpURLConnection.HTTP_OK) {
                throw IOException("the backend answered ${open.responseCode}")
            }
            val parser = SseParser()
            open.inputStream.bufferedReader(Charsets.UTF_8).use { lines ->
                while (isRunning()) {
                    val line = lines.readLine() ?: break
                    val event = parser.line(line) ?: continue
                    val tips = Tips.parse(event) ?: continue
                    onEvent()
                    listener.onTips(tips)
                }
            }
        } finally {
            synchronized(lock) { connection = null }
            open.disconnect()
        }
    }

    private fun pause(ms: Long) {
        synchronized(lock) {
            val until = System.nanoTime() + ms * 1_000_000
            while (running && !skipPause) {
                val left = (until - System.nanoTime()) / 1_000_000
                if (left <= 0) break
                lock.wait(left)
            }
            skipPause = false
        }
    }
}
