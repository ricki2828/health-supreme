package wtf.openstrap.openstrap_edge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * The brief the provider serves. The cases are the ones in
 * test/fixtures/readiness_brief_v1.json (the Dart test reads that file; keep the
 * two in step). Values are synthetic.
 */
class ReadinessBriefTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun base(vararg more: Pair<String, Any?>): Map<String, Any?> =
        mapOf<String, Any?>("v" to 1, "as_of" to 1766096400L, "derive_version" to 142) + more

    private val full = base(
        "recovery_pct" to 84, "hrv_ms" to 68.0, "hrv_delta_pct" to 9.0, "sleep_min" to 462,
        "sleep_debt_min" to 20, "strain_today" to 4.2, "strain_lo" to 13.0, "strain_hi" to 15.5,
        "illness_watch" to false, "max_hr_used" to 188, "resting_hr" to 52,
        "score_day" to "2025-12-18", "score" to 71, "score_delta" to -4, "score_parts" to 3, "score_of" to 3,
        "readiness_day" to "2025-12-18",
    )

    @Test fun readinessDayRules() {
        val ok = ReadinessBrief.validate(base("readiness_day" to "2025-12-17", "recovery_pct" to 31))
        assertEquals("2025-12-17", ok?.get("readiness_day"))
        assertEquals("survives the cache", ok, ReadinessBrief.decode(ReadinessBrief.encode(ok!!)))
        for (bad in listOf("2025-02-30", "18-12-2025", "")) {
            assertNull("readiness_day_bad $bad", ReadinessBrief.validate(base("readiness_day" to bad)))
        }
        assertNull("not text", ReadinessBrief.validate(base("readiness_day" to 20251218)))
    }

    @Test fun scoreRules() {
        val day = "score_day" to "2025-12-18"
        assertNotNull("a day with no score", ReadinessBrief.validate(base(day, "score_parts" to 1, "score_of" to 3)))
        assertNull("score_without_day", ReadinessBrief.validate(base("score" to 71)))
        for (bad in listOf("2025-13-40", "2025-02-30", "2025-12-18\n", "", "18-12-2025")) {
            assertNull("score_bad_day $bad", ReadinessBrief.validate(base("score_day" to bad, "score" to 71)))
        }
        assertNull("day is not text", ReadinessBrief.validate(base("score_day" to 20251218, "score" to 71)))
        assertNull("score_out_of_range", ReadinessBrief.validate(base(day, "score" to 101)))
        assertNull("score_delta_without_score", ReadinessBrief.validate(base(day, "score_delta" to 3)))
        assertNull("score_parts_without_of", ReadinessBrief.validate(base(day, "score" to 71, "score_parts" to 3)))
        assertNull("score_parts_above_of", ReadinessBrief.validate(base(day, "score" to 71, "score_parts" to 4, "score_of" to 3)))
    }

    @Test fun contractCasesAccepted() {
        assertNotNull("full", ReadinessBrief.validate(full))
        assertNotNull("minimal", ReadinessBrief.validate(base()))
        assertNotNull("recovery_only", ReadinessBrief.validate(base("recovery_pct" to 34)))
        assertEquals(true, ReadinessBrief.validate(base("recovery_pct" to 40, "illness_watch" to true))!!["illness_watch"])
        assertNotNull("ints from Dart arrive as Long too", ReadinessBrief.validate(base("recovery_pct" to 34L, "sleep_min" to 400L)))
    }

    @Test fun unknownExtraKeysAreDroppedNotServed() {
        val b = ReadinessBrief.validate(base("mood" to "great", "ok" to true))!!
        assertFalse(b.containsKey("mood"))
        assertFalse(b.containsKey("ok"))
        assertEquals(setOf("v", "as_of", "derive_version"), b.keys)
    }

    @Test fun contractCasesRefused() {
        assertNull("bad_version", ReadinessBrief.validate(mapOf("v" to 2, "as_of" to 1766096400L, "derive_version" to 142)))
        assertNull("missing_as_of", ReadinessBrief.validate(mapOf("v" to 1, "derive_version" to 142)))
        assertNull("missing_derive_version", ReadinessBrief.validate(mapOf("v" to 1, "as_of" to 1766096400L)))
        assertNull("recovery_out_of_range", ReadinessBrief.validate(base("recovery_pct" to 140)))
        assertNull("strain_lo_without_hi", ReadinessBrief.validate(base("strain_lo" to 13.0)))
        assertNull("strain_hi_without_lo", ReadinessBrief.validate(base("strain_hi" to 13.0)))
        assertNull("strain_lo_above_hi", ReadinessBrief.validate(base("strain_lo" to 15.5, "strain_hi" to 13.0)))
        assertNull("resting_above_max", ReadinessBrief.validate(base("max_hr_used" to 150, "resting_hr" to 160)))
        assertNull("nan_hrv", ReadinessBrief.validate(base("hrv_ms" to "NaN")))
        assertNull("nan_hrv as a number", ReadinessBrief.validate(base("hrv_ms" to Double.NaN)))
        assertNull("infinite hrv", ReadinessBrief.validate(base("hrv_ms" to Double.POSITIVE_INFINITY)))
        assertNull("hrv zero", ReadinessBrief.validate(base("hrv_ms" to 0.0)))
        assertNull("as_of too small", ReadinessBrief.validate(mapOf("v" to 1, "as_of" to 5L, "derive_version" to 1)))
        assertNull("string illness", ReadinessBrief.validate(base("illness_watch" to "no")))
        assertNull("negative version", ReadinessBrief.validate(mapOf("v" to 1, "as_of" to 1766096400L, "derive_version" to -1)))
        assertNull("string as_of", ReadinessBrief.validate(mapOf("v" to 1, "as_of" to "1766096400", "derive_version" to 1)))
        assertNull("empty", ReadinessBrief.validate(emptyMap()))
    }

    @Test fun textRoundTripsEveryField() {
        val b = ReadinessBrief.validate(full)!!
        assertEquals(b, ReadinessBrief.decode(ReadinessBrief.encode(b)))
    }

    @Test fun damagedTextIsRefusedWhole() {
        val good = ReadinessBrief.encode(ReadinessBrief.validate(full)!!)
        assertNull(ReadinessBrief.decode("garbage"))
        assertNull(ReadinessBrief.decode(good + "recovery_pct=5\n")) // a repeated key
        assertNull(ReadinessBrief.decode(good.replace("recovery_pct=84", "recovery_pct=eighty")))
        assertNull(ReadinessBrief.decode(good.replace("illness_watch=false", "illness_watch=maybe")))
        assertNull(ReadinessBrief.decode(good + "x".repeat(ReadinessBrief.MAX_BYTES)))
        assertNull(ReadinessBrief.decode(good.replace("hrv_ms=68.0", "hrv_ms=NaN")))
    }

    @Test fun cacheWritesAtomicallyAndReadsBack() {
        val f = File(tmp.root, "readiness_brief.cache")
        val cache = ReadinessBriefCache(f)
        assertNull("absent file", cache.read())
        val b = ReadinessBrief.validate(full)!!
        assertTrue(cache.write(b))
        assertEquals(b, cache.read())
        assertFalse("no temp file left", File(f.path + ".tmp").exists())
        // A newer brief replaces the older whole.
        val newer = ReadinessBrief.validate(base("recovery_pct" to 10))!!
        assertTrue(cache.write(newer))
        assertEquals(newer, cache.read())
    }

    @Test fun aTornOrOversizedFileReadsAsNone() {
        val f = File(tmp.root, "readiness_brief.cache")
        val cache = ReadinessBriefCache(f)
        f.writeText("v=1\nas_of=17660")
        assertNull(cache.read())
        f.writeText("v=1\nas_of=1766096400\nderive_version=142\n" + "pad=x\n".repeat(1000))
        assertNull(cache.read())
        cache.clear()
        assertFalse(f.exists())
    }

    @Test fun staleIsTheReceiversCallSoTheCacheIsServedAsWritten() {
        val old = ReadinessBrief.validate(mapOf("v" to 1, "as_of" to 1766031600L, "derive_version" to 142))!!
        val r = ReadinessBrief.reply(true) { old }
        assertEquals(true, r["ok"])
        assertEquals(1766031600L, r["as_of"])
    }

    @Test fun rejectedCallerGetsNothingAndTheCacheIsNeverOpened() {
        var opened = false
        val r = ReadinessBrief.reply(false) { opened = true; ReadinessBrief.validate(full) }
        assertEquals(mapOf<String, Any>("ok" to false, "reason" to "caller"), r)
        assertFalse(opened)
    }

    @Test fun noBriefYetIsNone() {
        assertEquals(mapOf<String, Any>("ok" to false, "reason" to "none"), ReadinessBrief.reply(true) { null })
        assertEquals(mapOf<String, Any>("ok" to false, "reason" to "none"), ReadinessBrief.reply(true) { throw RuntimeException("io") })
    }

    @Test fun aLinkReplayedFromRecentsIsIgnored() {
        val fromHistory = 0x00100000 // Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY
        assertTrue(DeepLinkBridge.fromHistory(fromHistory))
        assertFalse(DeepLinkBridge.fromHistory(0))
        assertFalse(DeepLinkBridge.acceptable("android.intent.action.VIEW", "healthsupreme", "healthsupreme://today", fromHistory))
        assertTrue(DeepLinkBridge.acceptable("android.intent.action.VIEW", "healthsupreme", "healthsupreme://today", 0x10000000))
    }

    @Test fun aWaitingLinkExpiresAndIsTakenOnce() {
        var now = 1000L
        val p = PendingLink(60_000L) { now }
        assertNull(p.take())
        p.offer("healthsupreme://today")
        now += 59_000
        assertEquals("healthsupreme://today", p.take())
        assertNull("only once", p.take())
        p.offer("healthsupreme://today")
        now += 61_000
        assertNull("expired", p.take())
        p.offer("healthsupreme://today")
        p.clear()
        assertNull("cleared by a reset", p.take())
        p.offer("healthsupreme://trajectory")
        p.offer("healthsupreme://today")
        assertEquals("newest wins", "healthsupreme://today", p.take())
    }

    @Test fun deepLinksOnlyAcceptOurViewIntents() {
        assertTrue(DeepLinkBridge.acceptable("android.intent.action.VIEW", "healthsupreme", "healthsupreme://today"))
        assertFalse(DeepLinkBridge.acceptable("android.intent.action.MAIN", "healthsupreme", "healthsupreme://today"))
        assertTrue("scheme case does not matter (Dart agrees)", DeepLinkBridge.acceptable("android.intent.action.VIEW", "HealthSupreme", "HEALTHSUPREME://today"))
        assertFalse(DeepLinkBridge.acceptable("android.intent.action.VIEW", "https", "https"))
        assertFalse(DeepLinkBridge.acceptable("android.intent.action.VIEW", "healthsupreme", null))
        assertFalse(DeepLinkBridge.acceptable("android.intent.action.VIEW", "healthsupreme", "healthsupreme://" + "a".repeat(3000)))
    }
}
