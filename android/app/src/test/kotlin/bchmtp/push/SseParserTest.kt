package bchmtp.push

import org.junit.Assert.assertEquals
import org.junit.Test

class SseParserTest {
    private fun events(stream: String): List<String> {
        val parser = SseParser()
        // Every line ends with "\n", so the last piece of the split is not a line.
        return stream.split("\n").dropLast(1).mapNotNull(parser::line)
    }

    @Test
    fun anEventEndsAtTheBlankLine() {
        assertEquals(listOf("""{"a":1}""", "{}"), events("data: {\"a\":1}\n\ndata: {}\n\n"))
    }

    @Test
    fun keepAliveCommentsAreNotEvents() {
        assertEquals(listOf("{}"), events(": keep-alive\n\n: keep-alive\n\ndata: {}\n\n: keep-alive\n\n"))
    }

    @Test
    fun anEventIsNotDeliveredBeforeItEnds() {
        assertEquals(emptyList<String>(), events("data: {}\n"))
    }

    @Test
    fun dataMaySpanLinesAndOmitTheSpace() {
        assertEquals(listOf("one\ntwo"), events("data:one\ndata: two\n\n"))
    }

    @Test
    fun otherFieldsAreIgnored() {
        assertEquals(listOf("{}"), events("event: tips\nid: 7\nretry: 1000\ndata: {}\n\nevent: empty\n\n"))
    }
}
