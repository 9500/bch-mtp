package bchmtp.push

import android.content.Context

/** What the user has chosen on the app's screen. */
class Settings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("settings", Context.MODE_PRIVATE)

    /** Whether blocks are forwarded to the watch at all. */
    var enabled: Boolean
        get() = prefs.getBoolean("enabled", false)
        set(value) = prefs.edit().putBoolean("enabled", value).apply()

    /**
     * The networks whose blocks are forwarded. Each message wakes the watch
     * face, so a network it does not show is better left out; the message
     * itself always carries the tips of both.
     */
    var networks: Set<String>
        get() = Tips.NETWORKS.filter { prefs.getBoolean("network.$it", it == Tips.NETWORKS.first()) }.toSet()
        set(value) {
            val edit = prefs.edit()
            for (network in Tips.NETWORKS) edit.putBoolean("network.$network", network in value)
            edit.apply()
        }
}
