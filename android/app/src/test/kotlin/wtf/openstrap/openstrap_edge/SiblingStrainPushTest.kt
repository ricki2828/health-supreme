package wtf.openstrap.openstrap_edge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Package allowlist, authority, extras typing and reply mapping of SiblingStrainPush. */
class SiblingStrainPushTest {
    // What Dart's standard codec delivers: Int for anything under 2^31, so the
    // timestamps arrive as Int and must go out as Long.
    private fun raw(): MutableMap<String, Any?> = mutableMapOf(
        "v" to 1, "app" to "run", "id" to "run-0001-abcd", "start_ts" to 1766040000, "end_ts" to 1766043600,
        "strain" to 11.4, "covered" to 0.99, "final" to true, "scored_at" to 1766044000, "sent_at" to 1766044001,
    )

    @Test fun targetsAreTheFourReleaseAndDogfoodPackagesNeverDebug() {
        assertEquals(
            setOf("app.runsupreme", "app.runsolo.dogfood", "app.gymsupreme", "app.gymsupreme.dogfood"),
            SiblingStrainPush.TARGETS,
        )
        assertTrue(SiblingStrainPush.TARGETS.none { it.endsWith(".debug") })
        assertFalse("app.runsolo" in SiblingStrainPush.TARGETS)
    }

    @Test fun authorityIsThePackagePlusHs() {
        assertEquals("app.gymsupreme.dogfood.hs", SiblingStrainPush.authority("app.gymsupreme.dogfood"))
        assertEquals("app.runsupreme.hs", SiblingStrainPush.authority("app.runsupreme"))
    }

    @Test fun timestampsGoOutAsLongStrainAsDouble() {
        val t = SiblingStrainPush.typedExtras(raw())!!
        assertTrue(t["v"] is Int)
        assertTrue(t["start_ts"] is Long)
        assertTrue(t["end_ts"] is Long)
        assertTrue(t["scored_at"] is Long)
        assertTrue(t["sent_at"] is Long)
        assertTrue(t["strain"] is Double)
        assertTrue(t["covered"] is Double)
        assertEquals(true, t["final"])
        assertFalse("avg_hr is optional", t.containsKey("avg_hr"))
        assertEquals(1766040000L, t["start_ts"])
    }

    @Test fun anIntStrainStillGoesOutAsDouble() {
        val r = raw(); r["strain"] = 7
        assertEquals(7.0, SiblingStrainPush.typedExtras(r)!!["strain"])
    }

    @Test fun avgHrIsKeptAsIntWhenGiven() {
        val r = raw(); r["avg_hr"] = 142L
        assertEquals(142, SiblingStrainPush.typedExtras(r)!!["avg_hr"])
    }

    @Test fun aMissingOrMistypedFieldIsRefused() {
        for (k in raw().keys) {
            val r = raw(); r.remove(k)
            assertNull("missing $k", SiblingStrainPush.typedExtras(r))
        }
        val r = raw(); r["final"] = "true"
        assertNull(SiblingStrainPush.typedExtras(r))
        val s = raw(); s["id"] = 5
        assertNull(SiblingStrainPush.typedExtras(s))
        assertNotNull(SiblingStrainPush.typedExtras(raw()))
    }

    @Test fun repliesMapToTheNamesDartReads() {
        assertEquals("sent", SiblingStrainPush.classify(true, null))
        assertEquals("rejectedCaller", SiblingStrainPush.classify(false, "caller"))
        assertEquals("rejectedPayload", SiblingStrainPush.classify(false, "payload"))
        assertEquals("error", SiblingStrainPush.classify(false, "other"))
        assertEquals("error", SiblingStrainPush.classify(false, null))
        assertEquals("error", SiblingStrainPush.classify(null, null))
    }
}
