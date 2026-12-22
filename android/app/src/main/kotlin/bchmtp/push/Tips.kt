package bchmtp.push

import org.json.JSONException
import org.json.JSONObject

/** One network's chain tip, as the backend reports it. */
data class Tip(val height: Int, val mtp: Int, val times: List<Int>)

/** The chain tips of the networks the backend has one for. */
data class Tips(val byNetwork: Map<String, Tip>) {

    /**
     * What the watch face is sent: when it was sent, and the tips in the
     * shape of the backend's own answer.
     *
     * Every number is an Int on purpose. Garmin's library sends a Long as a
     * Monkey C Long, which the watch face would not take for a Number.
     */
    fun message(sentAtSeconds: Int): Map<String, Any> = mapOf(
        "t" to sentAtSeconds,
        "tips" to byNetwork.mapValues { (_, tip) ->
            mapOf("height" to tip.height, "mtp" to tip.mtp, "times" to tip.times)
        },
    )

    /**
     * Names the blocks at the tip of the given networks. It changes when one
     * of them gets a new block, and is null when none of them has a tip.
     */
    fun key(networks: Set<String>): String? =
        NETWORKS.filter { it in networks && it in byNetwork }
            .joinToString(",") { "$it:${byNetwork.getValue(it).height}:${byNetwork.getValue(it).times.last()}" }
            .ifEmpty { null }

    companion object {
        /** The networks the watch face knows, by the backend's names. */
        val NETWORKS = listOf("mainnet", "chipnet")

        /** A block's timestamps over which the median time past is taken. */
        private const val MTP_SPAN = 11

        /**
         * Reads an event of the backend's stream: {"mainnet":{...},...}, or
         * {} when it has no tip to vouch for. A network whose tip is not as
         * expected is left out. Null if the event is not JSON at all.
         */
        fun parse(json: String): Tips? {
            val root = try {
                JSONObject(json)
            } catch (e: JSONException) {
                return null
            }
            val found = LinkedHashMap<String, Tip>()
            for (network in NETWORKS) {
                val tip = root.optJSONObject(network)?.let(::tip) ?: continue
                found[network] = tip
            }
            return Tips(found)
        }

        private fun tip(json: JSONObject): Tip? {
            val height = int(json.opt("height")) ?: return null
            val mtp = int(json.opt("mtp")) ?: return null
            val array = json.optJSONArray("times") ?: return null
            if (array.length() !in 1..MTP_SPAN) return null
            val times = (0 until array.length()).map { int(array.opt(it)) ?: return null }
            return Tip(height, mtp, times)
        }

        /** A whole number that fits an Int and is not negative, else null. */
        private fun int(value: Any?): Int? = when (value) {
            is Int -> value.takeIf { it >= 0 }
            is Long -> value.takeIf { it in 0..Int.MAX_VALUE }?.toInt()
            else -> null
        }
    }
}
