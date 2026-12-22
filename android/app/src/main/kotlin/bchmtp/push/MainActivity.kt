package bchmtp.push

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.view.View
import android.widget.Button
import android.widget.CheckBox
import android.widget.Switch
import android.widget.TextView
import java.util.Locale

/**
 * The app's one screen: switch the forwarding on and off, choose the
 * networks, and see whether each part of the way to the watch is working.
 */
class MainActivity : Activity() {

    private lateinit var settings: Settings
    private lateinit var enabled: Switch
    private lateinit var networkBoxes: Map<String, CheckBox>

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.main)
        settings = Settings(this)

        enabled = findViewById(R.id.enabled)
        enabled.isChecked = settings.enabled
        enabled.setOnCheckedChangeListener { _, on ->
            settings.enabled = on
            if (on) {
                askForNotifications()
                PushService.start(this)
            } else {
                PushService.stop(this)
            }
            show()
        }

        networkBoxes = mapOf(
            "mainnet" to findViewById(R.id.mainnet),
            "chipnet" to findViewById(R.id.chipnet),
        )
        val chosen = settings.networks
        for ((network, box) in networkBoxes) {
            box.isChecked = network in chosen
            box.setOnCheckedChangeListener { _, _ ->
                settings.networks = networkBoxes.filterValues { it.isChecked }.keys
                if (settings.enabled) PushService.start(this)
            }
        }

        findViewById<Button>(R.id.allow_notifications).setOnClickListener { askForNotifications() }
        findViewById<Button>(R.id.allow_background).setOnClickListener {
            // Opens Android's own question; the answer shows at the next onStart.
            startActivity(
                Intent(
                    android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName"),
                ),
            )
        }
    }

    override fun onStart() {
        super.onStart()
        Status.onChange = ::show
        // Android may have stopped the service while the app was away.
        if (settings.enabled && !Status.running) PushService.start(this)
        show()
    }

    override fun onStop() {
        Status.onChange = null
        super.onStop()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        show()
    }

    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !mayNotify()) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    private fun mayNotify() = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun mayRunInBackground() =
        getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)

    private fun show() {
        val on = settings.enabled
        findViewById<View>(R.id.status).visibility = if (on) View.VISIBLE else View.GONE
        findViewById<View>(R.id.allow_notifications).visibility = if (on && !mayNotify()) View.VISIBLE else View.GONE
        val restricted = on && !mayRunInBackground()
        findViewById<View>(R.id.allow_background).visibility = if (restricted) View.VISIBLE else View.GONE
        findViewById<View>(R.id.allow_background_why).visibility = if (restricted) View.VISIBLE else View.GONE
        if (!on) return

        findViewById<TextView>(R.id.backend).text = backendLine()
        findViewById<TextView>(R.id.watch).text = watchLine()
        findViewById<TextView>(R.id.push).text = pushLine()
    }

    private fun backendLine(): String {
        val tips = Status.tips
        return when {
            !Status.running -> getString(R.string.starting)
            Status.backendUp && tips != null && tips.byNetwork.isNotEmpty() -> getString(
                R.string.backend_up,
                tips.byNetwork.entries.joinToString(", ") { (network, tip) ->
                    "$network ${String.format(Locale.US, "%,d", tip.height)}"
                },
                PushService.clock(Status.tipsAt),
            )
            Status.backendUp -> getString(R.string.backend_no_tips)
            Status.backendDetail.isEmpty() -> getString(R.string.backend_connecting)
            else -> getString(R.string.backend_down, Status.backendDetail)
        }
    }

    private fun watchLine(): String = when (Status.link) {
        WatchLink.State.STARTING -> getString(R.string.watch_starting)
        WatchLink.State.NO_GARMIN_CONNECT -> getString(R.string.watch_no_garmin_connect)
        WatchLink.State.OLD_GARMIN_CONNECT -> getString(R.string.watch_old_garmin_connect)
        WatchLink.State.FAILED -> getString(R.string.watch_failed)
        WatchLink.State.READY -> when {
            Status.knownWatches == 0 -> getString(R.string.watch_none_paired)
            Status.connectedWatches.isEmpty() -> getString(R.string.watch_not_connected)
            Status.faceInstalled == false ->
                getString(R.string.watch_no_face, Status.connectedWatches.joinToString(", "))
            else -> getString(R.string.watch_connected, Status.connectedWatches.joinToString(", "))
        }
    }

    private fun pushLine(): String {
        if (Status.pushAt == 0L) return getString(R.string.push_none)
        val count = getString(R.string.push_count, Status.pushesTaken, Status.pushesFailed)
        val last = if (Status.pushOk) {
            getString(R.string.push_taken, PushService.clock(Status.pushAt))
        } else {
            getString(R.string.push_failed, PushService.clock(Status.pushAt), Status.pushDetail)
        }
        return "$last\n$count"
    }
}
