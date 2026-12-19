package wtf.openstrap.openstrap_edge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The live-HR lease and sample holder behind the provider's live_start / live_hr /
 * live_stop (contract: test/fixtures/live_hr_v1.json; the Dart test reads that file
 * and checks the constants here against it, which CI does run). Values are synthetic.
 * A fake clock and a fake scheduler stand in for SystemClock and Handler.
 */
class LiveHrBusTest {
    private class FakeSched(val clock: () -> Long) : LiveHrScheduler {
        class Task(val at: Long, val run: Runnable) { var cancelled = false }
        val tasks = mutableListOf<Task>()
        override fun postDelayed(delayMs: Long, task: Runnable): Any =
            Task(clock() + delayMs, task).also { tasks.add(it) }
        override fun cancel(token: Any) { (token as Task).cancelled = true }
        /** Runs every live task due at the current time, as the Handler would. */
        fun fire() {
            val due = tasks.filter { !it.cancelled && it.at <= clock() }
            due.forEach { it.cancelled = true; it.run.run() }
        }
        fun pending() = tasks.count { !it.cancelled }
    }

    private var now = 100_000L
    private var engine = true
    private var changes = 0
    private lateinit var sched: FakeSched
    private lateinit var bus: LiveHrBus
    private val run = setOf("run")

    @Before fun setUp() {
        now = 100_000L; engine = true; changes = 0
        sched = FakeSched { now }
        bus = LiveHrBus({ now }, sched, { engine }, { changes++ })
    }

    private val lid = "run-0123456789ab"
    private fun start(id: String = lid, app: Any? = "run", want: Any? = "hr", callers: Set<String> = run) =
        bus.handle("live_start", mapOf("lease_id" to id, "app" to app, "want" to want), callers)
    private fun hr(id: Any? = lid, callers: Set<String> = run) = bus.handle("live_hr", mapOf("lease_id" to id), callers)
    private fun stop(id: Any? = lid, callers: Set<String> = run) = bus.handle("live_stop", mapOf("lease_id" to id), callers)
    private fun reason(m: Map<String, Any?>) = m["reason"]

    @Test fun constantsMatchTheContract() {
        assertEquals(15, LiveHrBus.TTL_S)
        assertEquals(30, LiveHrBus.HR_MIN)
        assertEquals(230, LiveHrBus.HR_MAX)
    }

    @Test fun startOkAndEngineDown() {
        assertEquals(mapOf("ok" to true, "v" to 1, "state" to "streaming", "ttl_s" to 15), start())
        assertTrue(bus.isActive())
        bus.release()
        engine = false
        assertEquals(mapOf("ok" to true, "v" to 1, "state" to "engine_down", "ttl_s" to 15), start())
        assertTrue("a lease is still taken so Dart finds it on attach", bus.isActive())
    }

    @Test fun startRejectsEveryContractCase() {
        assertEquals("payload", reason(start(id = "abc")))
        assertEquals("payload", reason(start(id = "run/../0123456789")))
        assertEquals("payload", reason(start(id = "a".repeat(65))))
        assertEquals("payload", reason(start(id = "run-0123456789ab\n")))
        assertEquals("payload", reason(start(want = "strain")))
        assertEquals("payload", reason(start(want = null)))
        assertEquals("payload", reason(bus.handle("live_start", mapOf("lease_id" to 12345678, "app" to "run", "want" to "hr"), run)))
        assertEquals("payload", reason(start(app = null)))
        assertFalse("nothing was leased", bus.isActive())
        assertEquals(0, changes)
    }

    @Test fun anAppTheCallerIsNotRefusedAndLeavesNoLease() {
        assertEquals("caller", reason(start(app = "gym")))
        assertEquals("caller", reason(start(app = "gym", callers = setOf("gym"))))
        assertEquals("caller", reason(start(callers = setOf("gym"))))
        assertEquals("caller", reason(start(callers = emptySet())))
        assertFalse(bus.isActive())
        assertEquals(0, sched.pending())
    }

    @Test fun startChecksTheCallerBeforeReadingAnyExtra() {
        assertEquals("caller", reason(bus.handle("live_start", emptyMap(), emptySet())))
        assertEquals("caller", reason(bus.handle("live_start", emptyMap(), setOf("gym"))))
        assertFalse(bus.isActive())
    }

    @Test fun aGymCallerCannotReadRenewOrStopARunLease() {
        start()
        val gym = setOf("gym")
        assertEquals("caller", reason(hr(callers = gym)))
        assertEquals("caller", reason(stop(callers = gym)))
        assertEquals("caller", reason(hr(callers = emptySet())))
        assertTrue("the run lease is untouched", bus.isActive())
    }

    @Test fun unknownMethodAndHostileTypesNeverThrow() {
        assertEquals("payload", reason(bus.handle("live_nope", emptyMap(), run)))
        assertEquals("payload", reason(bus.handle("live_hr", emptyMap(), run)))
        assertEquals("payload", reason(hr(id = 5L)))
        assertEquals("payload", reason(hr(id = "short")))
        assertEquals("payload", reason(hr(id = "x".repeat(10_000))))
    }

    @Test fun hrWithoutALeaseOrWithTheWrongIdIsLease() {
        assertEquals("lease", reason(hr()))
        start()
        assertEquals("lease", reason(hr(id = "another-lease-id")))
        assertTrue("a wrong id does not end the real lease", bus.isActive())
        assertEquals("lease", reason(stop(id = "another-lease-id")))
        assertTrue(bus.isActive())
    }

    @Test fun noSampleIsOkWithoutHrBpm() {
        start()
        val r = hr()
        assertEquals(true, r["ok"]); assertEquals(1, r["v"])
        assertFalse(r.containsKey("hr_bpm")); assertFalse(r.containsKey("age_ms")); assertFalse(r.containsKey("contact"))
        assertEquals(0L, r["seq"])
        assertEquals("off", r["strap"])
    }

    @Test fun engineDownReportsStrapOff() {
        engine = false
        start()
        assertEquals("off", hr()["strap"])
    }

    @Test fun aSampleIsServedWithTrueAgeAndNeverRefreshed() {
        start()
        bus.setLink("searching")
        assertTrue(bus.putSample(142, true, 63))
        now += 180
        val a = hr()
        assertEquals(142, a["hr_bpm"]); assertEquals(180L, a["age_ms"]); assertEquals(true, a["contact"])
        assertEquals(63, a["battery_pct"]); assertEquals("connected", a["strap"]); assertEquals(0L, a["seq"])
        now += 2_000
        val b = hr()
        assertEquals("same sample, older, not refreshed", 2_180L, b["age_ms"])
        assertEquals("same sample keeps its seq", 0L, b["seq"])
        now += 4_000
        val c = hr()
        assertEquals(6_180L, c["age_ms"])
        assertEquals("a stale sample no longer says connected", "searching", c["strap"])
    }

    @Test fun seqIncrementsOnlyForNewSamplesAndSurvivesALeaseChange() {
        start()
        bus.putSample(100, true, null); assertEquals(0L, hr()["seq"])
        bus.putSample(101, true, null); assertEquals(1L, hr()["seq"])
        hr(); hr(); assertEquals(1L, hr()["seq"])
        stop()
        start(id = "run-second-lease-1")
        bus.putSample(102, true, null)
        assertEquals("never goes backwards across leases", 2L, hr(id = "run-second-lease-1")["seq"])
    }

    @Test fun contactFalseIsReportedNotHidden() {
        start()
        bus.putSample(71, false, null)
        val r = hr()
        assertEquals(71, r["hr_bpm"]); assertEquals(false, r["contact"])
    }

    @Test fun outOfRangeHrIsNotStored() {
        start()
        for (bad in listOf(0, -5, 29, 231, 10_000)) assertTrue(bus.putSample(bad, true, null))
        assertFalse(hr().containsKey("hr_bpm"))
        assertEquals("a bad value is not a new sample", 0L, hr()["seq"])
        bus.putSample(30, true, null); assertEquals(30, hr()["hr_bpm"])
        bus.putSample(230, true, null); assertEquals(230, hr()["hr_bpm"])
    }

    @Test fun batteryOutOfRangeIsLeftOut() {
        start()
        bus.putSample(120, true, 101); assertFalse(hr().containsKey("battery_pct"))
        bus.putSample(120, true, -1); assertFalse(hr().containsKey("battery_pct"))
        bus.putSample(120, true, 0); assertEquals(0, hr()["battery_pct"])
    }

    @Test fun samplesAreNotKeptWithoutALease() {
        assertFalse("no lease: not taken", bus.putSample(120, true, null))
        start()
        assertFalse("no sample from before the lease", hr().containsKey("hr_bpm"))
    }

    @Test fun linkOffIsReportedWhenNoFreshSample() {
        start()
        assertEquals("off until Dart says otherwise", "off", hr()["strap"])
        bus.setLink("searching"); assertEquals("searching", hr()["strap"])
        bus.setLink("bogus"); assertEquals("an unknown value changes nothing", "searching", hr()["strap"])
        bus.setLink("off"); assertEquals("off", hr()["strap"])
        bus.setLink("searching")
        bus.putSample(120, true, null); assertEquals("connected", hr()["strap"])
    }

    @Test fun linkOffBeatsARecentSample() {
        start(); bus.setLink("connected"); bus.putSample(120, true, null)
        assertEquals("connected", hr()["strap"])
        bus.setLink("off")
        assertEquals("off", hr()["strap"])
    }

    @Test fun theLinkIsDartsAndSurvivesAStopAndStartThatDartNeverSeesAsOff() {
        start(); bus.setLink("connected")
        stop()
        start()
        assertEquals("searching", hr()["strap"])
        bus.putSample(120, true, null)
        assertEquals("connected", hr()["strap"])
    }

    @Test fun aLeaseThatRanOutInsideLiveStartIsStillReportedAsChanged() {
        start()
        assertEquals(1, changes)
        now += 20_000 // ran out; no timer fired
        assertEquals(true, start(id = "run-second-lease-1")["ok"])
        assertEquals("the release inside the call was announced", 2, changes)
        assertTrue(bus.isActive())
    }

    @Test fun aLeaseThatRanOutBeforeARefusedCallIsReportedToo() {
        start()
        now += 20_000
        assertEquals("lease", reason(hr()))
        assertEquals(2, changes)
    }

    @Test fun renewExtendsTheLeaseAndLazyExpiryNeedsNoTimer() {
        start()
        now += 14_000; assertEquals(true, hr()["ok"])
        now += 14_000; assertEquals("renewed 14 s ago", true, hr()["ok"])
        now += 15_000 // exactly ttl since the last renew: released
        assertFalse(bus.isActive())
        assertEquals("lease", reason(hr()))
    }

    @Test fun watchdogReleasesAnUnrenewedLeaseOnItsOwn() {
        start()
        bus.putSample(120, true, null)
        assertEquals(1, sched.pending())
        now += 14_999; sched.fire(); assertTrue(bus.isActive())
        now += 1; sched.fire()
        assertFalse(bus.isActive())
        assertEquals("on, then off", 2, changes)
        assertEquals(0, sched.pending())
        start()
        assertFalse("the old sample did not survive the release", hr().containsKey("hr_bpm"))
    }

    @Test fun renewRearmsTheWatchdogWithoutLeavingOldOnesBehind() {
        start()
        now += 10_000; hr()
        now += 10_000; sched.fire()
        assertTrue("the first watchdog would have fired at +15 s; the renew moved it", bus.isActive())
        assertEquals(1, sched.pending())
        now += 5_000; sched.fire()
        assertFalse(bus.isActive())
    }

    @Test fun aStaleWatchdogFiringEarlyDoesNotEndALiveLease() {
        start()
        now += 5_000; hr()
        now += 11_000 // the first (cancelled-too-late) task is due; the lease was renewed 11 s ago
        sched.tasks.forEach { it.cancelled = false }
        sched.fire()
        assertTrue(bus.isActive())
        assertEquals("the stale task re-armed nothing: only the renewed one is pending", 1, sched.pending())
    }

    @Test fun replacementLeaseLastWinsAndOldIdIsGone() {
        start()
        start(id = "run-second-lease-1")
        assertEquals("lease", reason(hr(id = lid)))
        assertEquals(true, hr(id = "run-second-lease-1")["ok"])
        assertEquals("replacement is not an off-on flap", 1, changes)
        assertEquals(1, sched.pending())
    }

    @Test fun restartingTheSameLeaseKeepsOneLease() {
        start(); start()
        assertEquals(true, hr()["ok"])
        assertEquals(1, changes)
        assertEquals(1, sched.pending())
    }

    @Test fun liveStopReleasesAndCancelsTheWatchdog() {
        start()
        assertEquals(true, stop()["ok"])
        assertFalse(bus.isActive())
        assertEquals(0, sched.pending())
        assertEquals(2, changes)
    }

    @Test fun liveStopTwiceIsHarmless() {
        start(); stop()
        val second = stop()
        assertEquals("an unknown or expired lease is 'lease' (contract rule)", "lease", reason(second))
        assertFalse(bus.isActive())
        assertEquals(2, changes)
    }

    @Test fun releaseIsIdempotentAndNotifiesOnce() {
        start()
        bus.release(); bus.release()
        assertFalse(bus.isActive())
        assertEquals(2, changes)
    }

    @Test fun anExpiredLeaseDoesNotReviveOnItsOwnId() {
        start()
        now += 20_000
        assertEquals("lease", reason(hr()))
        assertEquals("lease", reason(stop()))
        assertEquals(true, start()["ok"])
    }

    @Test fun repliesCarryNoCallerData() {
        val r = start(id = "run-0123456789ab")
        assertFalse(r.values.any { it == "run-0123456789ab" })
        assertFalse(hr().values.any { it == "run-0123456789ab" })
    }

    @Test fun nothingNullIsEverPutInAReply() {
        start(); bus.putSample(120, true, null)
        for (r in listOf(start(), hr(), stop())) assertFalse(r.values.any { it == null })
    }
}
