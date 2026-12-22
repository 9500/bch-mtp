package bchmtp.push

/**
 * Picks the events out of a server-sent event stream, fed line by line.
 * Only the data of an event is kept: the backend sends nothing else.
 */
class SseParser {
    private val data = StringBuilder()
    private var hasData = false

    /** Takes the next line. Returns an event's data if the line ends one. */
    fun line(line: String): String? {
        if (line.isEmpty()) {
            if (!hasData) return null
            val event = data.toString()
            data.setLength(0)
            hasData = false
            return event
        }
        if (line.startsWith(":")) return null // a comment: the keep-alive
        val colon = line.indexOf(':')
        val field = if (colon < 0) line else line.substring(0, colon)
        if (field != "data") return null
        val value = if (colon < 0) "" else line.substring(colon + 1).removePrefix(" ")
        if (hasData) data.append('\n')
        data.append(value)
        hasData = true
        return null
    }
}
