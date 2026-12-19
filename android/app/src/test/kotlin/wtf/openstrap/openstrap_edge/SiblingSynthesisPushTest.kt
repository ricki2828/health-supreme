package wtf.openstrap.openstrap_edge

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Run-only targets and the typing of the `session_synthesis` extras. */
class SiblingSynthesisPushTest {
    private fun raw(): MutableMap<String, Any?> = mutableMapOf(
        "v" to 1, "app" to "run", "id" to "run-0001-abcd", "start_ts" to 1766040000, "end_ts" to 1766043600,
        "strain" to 11.4, "covered" to 0.99, "final" to true, "scored_at" to 1766044200, "sent_at" to 1766044201,
    )

    @Test fun onlyRunPackagesReceiveIt() {
        assertEquals(setOf("app.runsupreme", "app.runsolo.dogfood"), SiblingStrainPush.RUN_TARGETS)
        assertTrue(SiblingStrainPush.TARGETS.containsAll(SiblingStrainPush.RUN_TARGETS))
        assertTrue(SiblingStrainPush.RUN_TARGETS.none { it.startsWith("app.gym") })
        assertEquals("session_synthesis", SiblingStrainPush.METHOD_SYNTHESIS)
    }

    @Test fun requiredFieldsAreTypedAndOptionalOnesStayAbsent() {
        val t = SiblingStrainPush.typedSynthesisExtras(raw())!!
        assertTrue(t["start_ts"] is Long)
        assertTrue(t["strain"] is Double)
        assertEquals(true, t["final"])
        for (k in listOf("avg_hr", "max_hr", "zone_s", "hrr60_bpm", "recovery_eta_h")) {
            assertFalse("$k is not defaulted", t.containsKey(k))
        }
    }

    @Test fun zoneSecondsGoOutAsAnIntArrayOfFive() {
        val r = raw(); r["zone_s"] = listOf(120, 900, 1800L, 700, 80)
        val t = SiblingStrainPush.typedSynthesisExtras(r)!!
        assertArrayEquals(intArrayOf(120, 900, 1800, 700, 80), t["zone_s"] as IntArray)
        val r2 = raw(); r2["zone_s"] = intArrayOf(1, 2, 3, 4, 5)
        assertArrayEquals(intArrayOf(1, 2, 3, 4, 5), SiblingStrainPush.typedSynthesisExtras(r2)!!["zone_s"] as IntArray)
    }

    @Test fun aMalformedZoneVectorRefusesTheWholePush() {
        for (bad in listOf<Any?>(listOf(1, 2, 3, 4), listOf(1, 2, 3, 4, 5, 6), listOf(1, 2, "x", 4, 5), "1,2,3,4,5", null)) {
            val r = raw(); r["zone_s"] = bad
            assertNull("zone_s=$bad", SiblingStrainPush.typedSynthesisExtras(r))
        }
    }

    @Test fun optionalIntsKeepTheirValuesAndABadTypeRefuses() {
        val r = raw(); r["avg_hr"] = 142L; r["max_hr"] = 171; r["hrr60_bpm"] = 28; r["recovery_eta_h"] = 18
        val t = SiblingStrainPush.typedSynthesisExtras(r)!!
        assertEquals(142, t["avg_hr"]); assertEquals(171, t["max_hr"])
        assertEquals(28, t["hrr60_bpm"]); assertEquals(18, t["recovery_eta_h"])
        val bad = raw(); bad["hrr60_bpm"] = "28"
        assertNull(SiblingStrainPush.typedSynthesisExtras(bad))
    }

    @Test fun gymAMissingOrMistypedRequiredFieldIsRefused() {
        val g = raw(); g["app"] = "gym"
        assertNull(SiblingStrainPush.typedSynthesisExtras(g))
        for (k in raw().keys) {
            val r = raw(); r.remove(k)
            assertNull("missing $k", SiblingStrainPush.typedSynthesisExtras(r))
        }
        val r = raw(); r["final"] = "true"
        assertNull(SiblingStrainPush.typedSynthesisExtras(r))
        assertNotNull(SiblingStrainPush.typedSynthesisExtras(raw()))
    }
}
