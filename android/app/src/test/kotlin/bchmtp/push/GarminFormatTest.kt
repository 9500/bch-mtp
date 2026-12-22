package bchmtp.push

import com.garmin.monkeybrains.serialization.MonkeyType
import com.garmin.monkeybrains.serialization.Serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The watch message, put through the serializer Garmin's library sends it with. */
class GarminFormatTest {
    private val tips = Tips(
        mapOf(
            "mainnet" to Tip(982872, 1797962754, List(11) { 1797958200 + 300 * it }),
            "chipnet" to Tip(386326, 1797965509, listOf(1797965509, 1797965600)),
        ),
    )

    /** A decoded message as plain maps, lists and values. */
    private fun plain(value: MonkeyType<*>): Any? = when (val java = value.toJava()) {
        is Map<*, *> -> java.entries.associate { (k, v) -> plain(k as MonkeyType<*>) to plain(v as MonkeyType<*>) }
        is List<*> -> java.map { plain(it as MonkeyType<*>) }
        else -> java
    }

    @Test
    fun theWatchMessageSurvivesGarminsSerializer() {
        val message = tips.message(1797965900)
        val sent = Serializer.deserialize(Serializer.serialize(message)).single()
        assertEquals(message, plain(sent))
    }

    @Test
    fun everyNumberIsSentAsAMonkeyCNumber() {
        // What the watch face checks with `instanceof Number`.
        fun check(value: MonkeyType<*>) {
            when (value.mType) {
                MonkeyType.HASH, MonkeyType.ARRAY -> {
                    @Suppress("UNCHECKED_CAST")
                    val children = value.javaClass.getMethod("getChildren").invoke(value) as List<MonkeyType<*>>
                    children.forEach(::check)
                }
                else -> assertTrue("type ${value.mType} of ${value.toJava()}", value.mType == MonkeyType.INT || value.mType == MonkeyType.STRING)
            }
        }
        check(Serializer.deserialize(Serializer.serialize(tips.message(1797965900))).single())
    }

    @Test
    fun theMessageIsSmall() {
        // The watch hands at most about 8 KB from its background service to the watch face.
        assertTrue(Serializer.serialize(tips.message(1797965900)).size < 1024)
    }
}
