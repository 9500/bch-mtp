package bchmtp.push

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Keeps the backend's stream of chain tips open and forwards each new block
 * to the watch face, which shows it seconds later instead of at its next
 * fetch, minutes later.
 *
 * It runs as a foreground service so that Android keeps it alive while the
 * app is not on screen. Everything but the stream's own thread happens on
 * the main thread.
 */
class PushService : Service() {

    private val main = Handler(Looper.getMainLooper())
    private val outbox = Outbox()
    private lateinit var settings: Settings
    private lateinit var link: WatchLink
    private lateinit var stream: TipStream
    private lateinit var wakeLock: PowerManager.WakeLock

    /** The tips to forward. Null while the stream is down. */
    private var tips: Tips? = null

    /** Counts the messages, to tell a late answer from the current one's. */
    private var sendNumber = 0
    private var stopped = false
    private var networkSeen = false
    private var shownText = ""

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        settings = Settings(this)
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.channel_name), NotificationManager.IMPORTANCE_LOW),
        )
        showNotification(getString(R.string.notification_starting))

        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "bchmtp:push")
            .apply { setReferenceCounted(false) }

        Status.reset()
        Status.running = true
        link = WatchLink(this, onChange = ::statusChanged, onWatchConnected = {
            outbox.watchConnected()
            schedule()
        })
        link.start()

        stream = TipStream(Config.STREAM_URL, object : TipStream.Listener {
            override fun onTips(tips: Tips) {
                main.post { streamUp(tips) }
            }

            override fun onDown(reason: String) {
                main.post { streamDown(reason) }
            }
        })
        stream.start()

        getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(networkCallback)
        main.postDelayed(lookAfterLink, LINK_CHECK_MS)
    }

    /** Also called when a setting changes, to take it up. */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        offerTips()
        return START_STICKY
    }

    override fun onDestroy() {
        stopped = true
        main.removeCallbacksAndMessages(null)
        try {
            getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(networkCallback)
        } catch (e: IllegalArgumentException) {
            // It was never registered.
        }
        stream.stop()
        link.stop()
        if (wakeLock.isHeld) wakeLock.release()
        Status.reset()
        Status.changed()
        super.onDestroy()
    }

    // ---- The stream --------------------------------------------------------

    private fun streamUp(newTips: Tips) {
        if (stopped) return
        tips = newTips
        Status.backendUp = true
        Status.backendDetail = ""
        Status.tips = newTips
        Status.tipsAt = System.currentTimeMillis()
        offerTips()
        statusChanged()
    }

    /**
     * Without the stream nobody says the tips are still the latest, so none
     * are sent, not even to a watch that connects.
     */
    private fun streamDown(reason: String) {
        if (stopped) return
        tips = null
        Status.backendUp = false
        Status.backendDetail = reason
        offerTips()
        statusChanged()
    }

    /** The phone moved to another network: the old connection is dead. */
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            // The first call only reports the network the stream started on.
            if (networkSeen) stream.reconnect()
            networkSeen = true
        }
    }

    // ---- Sending -----------------------------------------------------------

    private fun offerTips() {
        outbox.want(tips?.key(settings.networks))
        schedule()
    }

    private fun schedule() {
        main.removeCallbacks(send)
        val due = outbox.dueIn(SystemClock.elapsedRealtime()) ?: return
        main.postDelayed(send, due)
    }

    private val send = Runnable {
        val current = tips
        val now = SystemClock.elapsedRealtime()
        if (stopped || current == null || outbox.dueIn(now) != 0L) {
            schedule()
            return@Runnable
        }
        // No watch in reach: the tips go out when one connects.
        if (!link.hasConnectedWatch) return@Runnable

        val number = ++sendNumber
        outbox.started(now)
        wakeLock.acquire(SEND_TIMEOUT_MS + 5_000)
        // Stamped as it leaves: the stream is up, so these are the tips now.
        val sentAt = (System.currentTimeMillis() / 1000).toInt()
        val started = link.send(current.message(sentAt)) { ok, detail ->
            main.post { sent(number, ok, detail) }
        }
        if (started) {
            main.postDelayed({ sent(number, false, getString(R.string.push_unanswered)) }, SEND_TIMEOUT_MS)
        } else {
            sent(number, false, getString(R.string.push_no_watch))
        }
    }

    /** The answer to message [number], or its timeout: whichever is first. */
    private fun sent(number: Int, ok: Boolean, detail: String) {
        if (stopped || number != sendNumber || !outbox.isSending) return
        outbox.finished(SystemClock.elapsedRealtime(), ok)
        if (wakeLock.isHeld) wakeLock.release()
        Status.pushAt = System.currentTimeMillis()
        Status.pushOk = ok
        Status.pushDetail = detail
        if (ok) Status.pushesTaken++ else Status.pushesFailed++
        statusChanged()
        schedule()
    }

    // ---- The link to Garmin Connect ----------------------------------------

    /**
     * Garmin Connect is restarted by Android, updated, or stopped to save
     * battery, without telling: look every minute, and connect again if the
     * link is gone.
     */
    private val lookAfterLink = object : Runnable {
        override fun run() {
            if (stopped) return
            when (link.state) {
                WatchLink.State.READY -> link.refresh()
                WatchLink.State.STARTING -> Unit
                else -> {
                    link.stop()
                    link.start()
                }
            }
            main.postDelayed(this, LINK_CHECK_MS)
        }
    }

    // ---- What the user sees ------------------------------------------------

    private fun statusChanged() {
        if (stopped) return
        val text = when {
            !Status.backendUp -> getString(R.string.notification_no_backend)
            Status.link != WatchLink.State.READY -> getString(R.string.notification_no_garmin_connect)
            Status.connectedWatches.isEmpty() -> getString(R.string.notification_no_watch)
            Status.pushAt == 0L -> getString(R.string.notification_ready)
            Status.pushOk -> getString(R.string.notification_sent, clock(Status.pushAt))
            else -> getString(R.string.notification_not_sent, clock(Status.pushAt))
        }
        showNotification(text)
        Status.changed()
    }

    private fun showNotification(text: String) {
        if (text == shownText) return
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_push)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
        if (shownText.isEmpty()) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(NOTIFICATION, notification)
            }
        } else {
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification)
        }
        shownText = text
    }

    companion object {
        private const val CHANNEL = "forwarding"
        private const val NOTIFICATION = 1

        /** How long Garmin Connect has to say what became of a message. */
        private const val SEND_TIMEOUT_MS = 20_000L
        private const val LINK_CHECK_MS = 60_000L

        fun clock(wallMs: Long): String = SimpleDateFormat("HH:mm:ss", Locale.getDefault()).format(Date(wallMs))

        /** Starts the service, or has a running one take up changed settings. */
        fun start(context: Context) {
            context.startForegroundService(Intent(context, PushService::class.java))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, PushService::class.java))
        }
    }
}
