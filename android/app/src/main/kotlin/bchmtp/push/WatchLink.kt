package bchmtp.push

import android.content.Context
import com.garmin.android.connectiq.ConnectIQ
import com.garmin.android.connectiq.IQApp
import com.garmin.android.connectiq.IQDevice

/**
 * The way to the watch: Garmin's library hands a message to the Garmin
 * Connect app, which sends it over Bluetooth to the watch face.
 *
 * Use it on the main thread; its callbacks come on the main thread too.
 */
class WatchLink(
    context: Context,
    /** Something [Status] shows has changed. */
    private val onChange: () -> Unit,
    /** A watch has connected. */
    private val onWatchConnected: () -> Unit,
) {
    enum class State {
        STARTING,
        READY,

        /** Garmin Connect is not installed, or too old for this. */
        NO_GARMIN_CONNECT,
        OLD_GARMIN_CONNECT,

        /** Garmin Connect did not answer; [start] tries again. */
        FAILED,
    }

    private val context = context.applicationContext
    private val connectIq = ConnectIQ.getInstance(this.context, ConnectIQ.IQConnectType.WIRELESS)
    private val face = IQApp(Config.WATCH_APP_ID)

    /** The watches paired in Garmin Connect, by their identifier. */
    private val watches = LinkedHashMap<Long, IQDevice>()
    private val connected = LinkedHashSet<Long>()
    private var faceInstalled: Boolean? = null

    var state = State.STARTING
        private set

    val hasConnectedWatch: Boolean get() = state == State.READY && connected.isNotEmpty()

    /** Connects to Garmin Connect. Also the way to try again after a failure. */
    fun start() {
        state = State.STARTING
        watches.clear()
        connected.clear()
        faceInstalled = null
        try {
            connectIq.initialize(context, false, sdkListener)
        } catch (e: Exception) {
            state = State.FAILED
        }
        report()
    }

    fun stop() {
        try {
            connectIq.unregisterAllForEvents()
            connectIq.shutdown(context)
        } catch (e: Exception) {
            // It was not connected.
        }
        state = State.STARTING
        watches.clear()
        connected.clear()
    }

    /**
     * Looks up the paired watches and whether each is connected. Garmin
     * Connect announces changes, but a watch paired later is only found here.
     */
    fun refresh() {
        if (state != State.READY) return
        try {
            for (watch in connectIq.knownDevices.orEmpty()) {
                val id = watch.deviceIdentifier
                if (watches.put(id, watch) == null) {
                    connectIq.registerForDeviceEvents(watch) { device, status -> setStatus(device, status) }
                }
                setStatus(watch, connectIq.getDeviceStatus(watch))
            }
        } catch (e: Exception) {
            state = State.FAILED
        }
        report()
    }

    /**
     * Sends [message] to the watch face on every connected watch. [done] is
     * called once: true if Garmin Connect reports that every watch took it,
     * else false with the reason. False is returned, and [done] not called,
     * if no watch is connected.
     */
    fun send(message: Map<String, Any>, done: (ok: Boolean, detail: String) -> Unit): Boolean {
        val targets = watches.values.filter { it.deviceIdentifier in connected }
        if (state != State.READY || targets.isEmpty()) return false
        var waiting = targets.size
        var failure: String? = null
        fun answered(problem: String?) {
            if (problem != null) failure = problem
            if (--waiting == 0) done(failure == null, failure ?: "taken")
        }
        for (watch in targets) {
            try {
                connectIq.sendMessage(watch, face, message) { _, _, status ->
                    answered(if (status == ConnectIQ.IQMessageStatus.SUCCESS) null else status?.name ?: "no status")
                }
            } catch (e: Exception) {
                // Garmin Connect has gone away.
                state = State.FAILED
                answered(e.javaClass.simpleName)
            }
        }
        return true
    }

    private val sdkListener = object : ConnectIQ.ConnectIQListener {
        override fun onSdkReady() {
            state = State.READY
            refresh()
        }

        override fun onInitializeError(status: ConnectIQ.IQSdkErrorStatus?) {
            state = when (status) {
                ConnectIQ.IQSdkErrorStatus.GCM_NOT_INSTALLED -> State.NO_GARMIN_CONNECT
                ConnectIQ.IQSdkErrorStatus.GCM_UPGRADE_NEEDED -> State.OLD_GARMIN_CONNECT
                else -> State.FAILED
            }
            report()
        }

        override fun onSdkShutDown() {
            state = State.FAILED
            connected.clear()
            report()
        }
    }

    private fun setStatus(watch: IQDevice, status: IQDevice.IQDeviceStatus?) {
        val id = watch.deviceIdentifier
        if (status == IQDevice.IQDeviceStatus.CONNECTED) {
            if (connected.add(id)) {
                lookForFace(watch)
                report()
                onWatchConnected()
            }
        } else if (connected.remove(id)) {
            report()
        }
    }

    /** Asks whether the watch face is installed on [watch], for the screen. */
    private fun lookForFace(watch: IQDevice) {
        try {
            connectIq.getApplicationInfo(
                Config.WATCH_APP_ID,
                watch,
                object : ConnectIQ.IQApplicationInfoListener {
                    override fun onApplicationInfoReceived(app: IQApp?) {
                        faceInstalled = app?.status != IQApp.IQAppStatus.NOT_INSTALLED &&
                            app?.status != IQApp.IQAppStatus.NOT_SUPPORTED
                        report()
                    }

                    override fun onApplicationNotInstalled(applicationId: String?) {
                        faceInstalled = false
                        report()
                    }
                },
            )
        } catch (e: Exception) {
            // Only a hint for the screen: do without.
        }
    }

    private fun report() {
        Status.link = state
        Status.knownWatches = watches.size
        Status.connectedWatches = watches.values
            .filter { it.deviceIdentifier in connected }
            .map { it.friendlyName?.takeIf(String::isNotBlank) ?: "watch" }
        Status.faceInstalled = faceInstalled.takeIf { connected.isNotEmpty() }
        onChange()
    }
}
