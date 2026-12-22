package bchmtp.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TipsTest {
    private val event = """{"mainnet":{"height":982872,"mtp":1797962754,"times":[1797958200,1797958344,1797958412,""" +
        """1797958996,1797959329,1797960411,1797962508,1797962754,1797963263,1797963672,1797964074]},""" +
        """"chipnet":{"height":386326,"mtp":1797965509,"times":[1797965509,1797965600]}}"""

    @Test
    fun readsEveryNetworkOfAnEvent() {
        val tips = Tips.parse(event)!!
        assertEquals(setOf("mainnet", "chipnet"), tips.byNetwork.keys)
        val mainnet = tips.byNetwork.getValue("mainnet")
        assertEquals(982872, mainnet.height)
        assertEquals(1797962754, mainnet.mtp)
        assertEquals(11, mainnet.times.size)
        assertEquals(1797964074, mainnet.times.last())
        assertEquals(Tip(386326, 1797965509, listOf(1797965509, 1797965600)), tips.byNetwork["chipnet"])
    }

    @Test
    fun anEmptyEventHasNoTips() {
        val tips = Tips.parse("{}")!!
        assertTrue(tips.byNetwork.isEmpty())
        assertNull(tips.key(setOf("mainnet", "chipnet")))
    }

    @Test
    fun whatIsNotAnEventIsRefused() {
        assertNull(Tips.parse("not json"))
        assertNull(Tips.parse(""))
    }

    @Test
    fun aNetworkWithAnUnexpectedTipIsLeftOut() {
        val good = """"mainnet":{"height":5,"mtp":1700000000,"times":[1700000000]}"""
        for (bad in listOf(
            """{"height":"5","mtp":1700000000,"times":[1700000000]}""", // a string
            """{"height":5.5,"mtp":1700000000,"times":[1700000000]}""", // a fraction
            """{"height":-5,"mtp":1700000000,"times":[1700000000]}""", // negative
            """{"height":5,"mtp":17000000000,"times":[1700000000]}""", // too large for the watch
            """{"height":5,"mtp":1700000000,"times":[]}""", // no block times
            """{"height":5,"mtp":1700000000,"times":[1,2,3,4,5,6,7,8,9,10,11,12]}""", // too many
            """{"height":5,"mtp":1700000000,"times":[1700000000,null]}""",
            """{"height":5,"mtp":1700000000}""",
            """[1,2,3]""",
        )) {
            val tips = Tips.parse("""{$good,"chipnet":$bad}""")!!
            assertEquals("for $bad", setOf("mainnet"), tips.byNetwork.keys)
        }
    }

    @Test
    fun anUnknownNetworkIsIgnored() {
        val tips = Tips.parse("""{"testnet":{"height":5,"mtp":1700000000,"times":[1700000000]}}""")!!
        assertTrue(tips.byNetwork.isEmpty())
    }

    @Test
    fun theKeyChangesWithABlockOfAChosenNetworkOnly() {
        fun tips(mainnet: Int, chipnet: Int) = Tips(
            mapOf(
                "mainnet" to Tip(mainnet, 1700000000, listOf(1700000000 + mainnet)),
                "chipnet" to Tip(chipnet, 1700000000, listOf(1700000000 + chipnet)),
            ),
        )
        val mainnetOnly = setOf("mainnet")
        val before = tips(100, 500)
        assertEquals(before.key(mainnetOnly), tips(100, 501).key(mainnetOnly))
        assertTrue(before.key(mainnetOnly) != tips(101, 500).key(mainnetOnly))
        assertTrue(before.key(setOf("mainnet", "chipnet")) != tips(100, 501).key(setOf("mainnet", "chipnet")))
        // A block replaced by another at the same height is a new tip too.
        val reorganised = Tips(before.byNetwork + ("mainnet" to Tip(100, 1700000000, listOf(1700000999))))
        assertTrue(before.key(mainnetOnly) != reorganised.key(mainnetOnly))
        // A chosen network the backend has no tip for does not count.
        assertNull(Tips(mapOf("chipnet" to Tip(1, 2, listOf(3)))).key(mainnetOnly))
        assertNull(before.key(emptySet()))
    }

    @Test
    fun theWatchMessageCarriesOnlyTypesTheWatchFaceTakes() {
        val message = Tips.parse(event)!!.message(1797965900)
        assertEquals(setOf("t", "tips"), message.keys)
        assertEquals(1797965900, message["t"])
        @Suppress("UNCHECKED_CAST")
        val tips = message["tips"] as Map<String, Map<String, Any>>
        assertEquals(setOf("mainnet", "chipnet"), tips.keys)
        val chipnet = tips.getValue("chipnet")
        assertEquals(setOf("height", "mtp", "times"), chipnet.keys)
        assertEquals(386326, chipnet["height"])
        assertEquals(listOf(1797965509, 1797965600), chipnet["times"])
        // Int, not Long: see Tips.message.
        fun check(value: Any?) {
            when (value) {
                is Map<*, *> -> value.forEach { (k, v) -> assertTrue(k is String); check(v) }
                is List<*> -> value.forEach(::check)
                else -> assertTrue("$value is ${value?.javaClass}", value is Int)
            }
        }
        check(message)
    }
}
