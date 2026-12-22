package bchmtp.push

/**
 * What the service is doing, for the app's screen to show. Written and read
 * on the main thread only.
 */
object Status {
    var running = false

    /** The stream from the backend. */
    var backendUp = false
    var backendDetail = ""
    var tips: Tips? = null
    var tipsAt = 0L

    /** The link to the watch through Garmin Connect. */
    var link = WatchLink.State.STARTING
    var connectedWatches: List<String> = emptyList()
    var knownWatches = 0

    /** Whether the watch face is on the connected watch; null if not known. */
    var faceInstalled: Boolean? = null

    /** The last message to the watch. Times are wall-clock milliseconds. */
    var pushAt = 0L
    var pushOk = false
    var pushDetail = ""
    var pushesTaken = 0
    var pushesFailed = 0

    /** Called after every change. */
    var onChange: (() -> Unit)? = null

    fun changed() {
        onChange?.invoke()
    }

    fun reset() {
        running = false
        backendUp = false
        backendDetail = ""
        tips = null
        link = WatchLink.State.STARTING
        connectedWatches = emptyList()
        knownWatches = 0
        faceInstalled = null
    }
}
