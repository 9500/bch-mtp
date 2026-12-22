package bchmtp.push

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Starts forwarding again after the phone restarts or the app is updated. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val wanted = intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        if (wanted && Settings(context).enabled) {
            PushService.start(context)
        }
    }
}
