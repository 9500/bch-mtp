package bchmtp.push

import com.sun.net.httpserver.HttpServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class TipStreamTest {
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
    private val url get() = "http://127.0.0.1:${server.address.port}/v1/stream"

    /** What the stream reported: a height for tips, "down" for a break. */
    private val reports = LinkedBlockingQueue<String>()
    private val listener = object : TipStream.Listener {
        override fun onTips(tips: Tips) {
            reports.add(tips.byNetwork["mainnet"]?.height?.toString() ?: "none")
        }

        override fun onDown(reason: String) {
            reports.add("down")
        }
    }
    private var stream: TipStream? = null

    private fun next(): String = reports.poll(5, TimeUnit.SECONDS) ?: throw AssertionError("nothing reported")

    private fun event(height: Int) = "data: {\"mainnet\":{\"height\":$height,\"mtp\":1700000000,\"times\":[1700000000]}}\n\n"

    @After
    fun tearDown() {
        stream?.stop()
        server.stop(0)
    }

    @Test
    fun deliversEachEventAndConnectsAgainAfterABreak() {
        val connections = AtomicInteger()
        server.createContext("/v1/stream") { exchange ->
            val n = connections.incrementAndGet()
            exchange.responseHeaders.add("Content-Type", "text/event-stream")
            exchange.sendResponseHeaders(200, 0)
            exchange.responseBody.use { body ->
                body.write(": keep-alive\n\n".toByteArray())
                body.write(event(100 * n).toByteArray())
                body.flush()
                body.write("data: {}\n\n".toByteArray())
                body.write(event(100 * n + 1).toByteArray())
                body.flush()
            } // closing the body ends the stream
        }
        server.start()
        stream = TipStream(url, listener, retryMs = listOf(50)).also { it.start() }

        assertEquals(listOf("100", "none", "101", "down"), List(4) { next() })
        assertEquals(listOf("200", "none", "201", "down"), List(4) { next() })
    }

    @Test
    fun reportsABackendThatRefuses() {
        server.createContext("/v1/stream") { exchange ->
            exchange.sendResponseHeaders(503, -1)
            exchange.close()
        }
        server.start()
        stream = TipStream(url, listener, retryMs = listOf(50)).also { it.start() }
        assertEquals("down", next())
        assertEquals("down", next())
    }

    @Test
    fun takesASilentConnectionForDead() {
        server.createContext("/v1/stream") { exchange ->
            exchange.sendResponseHeaders(200, 0)
            exchange.responseBody.write(event(7).toByteArray())
            exchange.responseBody.flush()
            Thread.sleep(2_000) // says nothing more, and does not close
            exchange.close()
        }
        server.start()
        stream = TipStream(url, listener, readTimeoutMs = 200, retryMs = listOf(50)).also { it.start() }
        assertEquals("7", next())
        val started = System.nanoTime()
        assertEquals("down", next())
        assertTrue("noticed within the timeout", System.nanoTime() - started < 1_500_000_000)
    }

    @Test
    fun reconnectDoesNotWaitForThePause() {
        val connections = AtomicInteger()
        server.createContext("/v1/stream") { exchange ->
            val n = connections.incrementAndGet()
            exchange.sendResponseHeaders(200, 0)
            exchange.responseBody.write(event(n).toByteArray())
            exchange.responseBody.flush()
            Thread.sleep(3_000)
            exchange.close()
        }
        server.executor = java.util.concurrent.Executors.newCachedThreadPool()
        server.start()
        stream = TipStream(url, listener, retryMs = listOf(60_000)).also { it.start() }
        assertEquals("1", next())
        stream!!.reconnect()
        assertEquals("down", next())
        assertEquals("2", next())
    }
}
