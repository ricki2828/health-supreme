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
 * The payload and caller checks of SiblingProvider. The eight payload cases are
 * the ones in test/fixtures/sibling_signal_v1.json (the Dart test reads that
 * file; keep the two in step).
 */
class SiblingSignalsTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun extras(
        event: String = "start", app: String = "run", kind: String = app, id: String = "run-0001-abcd",
        v: Any? = 1, start: Any? = 1766040000L, end: Any? = null, sent: Any? = 1766040001L,
    ): Map<String, Any?> = buildMap {
        put("v", v); put("app", app); put("id", id); put("event", event); put("kind", kind)
        put("start_ts", start); if (end != null) put("end_ts", end); put("sent_at", sent)
    }

    @Test fun contractCases() {
        assertNotNull(SiblingSignals.parse(extras("start")))
        assertNotNull(SiblingSignals.parse(extras("end", end = 1766043600L, sent = 1766043601L)))
        assertNotNull(SiblingSignals.parse(extras("edit", "gym", id = "gym-0001-abcd", start = 1766050000L, end = 1766053000L)))
        assertNotNull(SiblingSignals.parse(extras("delete", end = 1766043600L)))
        assertNull("end without end_ts", SiblingSignals.parse(extras("end")))
        assertNull("end before start", SiblingSignals.parse(extras("end", "gym", id = "gym-0002-abcd", start = 1766053000L, end = 1766050000L)))
        assertNull("bad version", SiblingSignals.parse(extras(v = 2)))
        assertNull("app and kind differ", SiblingSignals.parse(extras(app = "gym", kind = "run", id = "gym-0003-abcd")))
    }

    @Test fun refusesWhatTheContractDoesNotAllow() {
        assertNull(SiblingSignals.parse(extras(id = "../etc/passwd")))
        assertNull(SiblingSignals.parse(extras(id = "short")))
        assertNull(SiblingSignals.parse(extras(event = "pause")))
        assertNull(SiblingSignals.parse(extras(start = "1766040000")))
        assertNull(SiblingSignals.parse(extras(start = 0L)))
        assertNull(SiblingSignals.parse(extras("start", end = 1766043600L)))
        assertNull(SiblingSignals.parse(emptyMap()))
    }

    @Test fun jsonIsOneLineAndRoundTripsTheFields() {
        val s = SiblingSignals.parse(extras("end", end = 1766043600L, sent = 1766043601L))!!
        assertEquals(
            "{\"v\":1,\"app\":\"run\",\"id\":\"run-0001-abcd\",\"event\":\"end\",\"kind\":\"run\"," +
                "\"start_ts\":1766040000,\"end_ts\":1766043600,\"sent_at\":1766043601}",
            s.toJson(),
        )
    }

    private val dogfood = SiblingAllowlist.CERTS.getValue("app.runsolo").first()
    private val certs = mapOf("app.runsolo.dogfood" to setOf(dogfood))

    @Test fun anAllowlistedPackageWithItsCertIsBelieved() {
        assertTrue(SiblingSignals.callerAllowed("run", listOf("app.runsolo.dogfood")) { certs[it] })
    }

    @Test fun aWrongCertIsRefused() {
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.runsolo.dogfood")) { setOf("00".repeat(32)) })
        // Gym's cert does not vouch for a Run package, nor the reverse.
        val gym = SiblingAllowlist.CERTS.getValue("app.gymsupreme")
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.runsolo.dogfood")) { gym })
    }

    @Test fun anUnreadableCertEmptyCertOrUnknownPackageFailsClosed() {
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.runsolo.dogfood")) { null })
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.runsolo.dogfood")) { emptySet() })
        assertFalse(SiblingSignals.callerAllowed("run", emptyList()) { certs[it] })
        assertFalse(SiblingSignals.callerAllowed("run", listOf("com.example.evil")) { setOf(dogfood) })
    }

    @Test fun theNamePrefixNeedsAWholeSegment() {
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.runsolox")) { setOf(dogfood) })
        assertTrue(SiblingSignals.callerAllowed("run", listOf("app.runsolo")) { setOf(dogfood) })
    }

    @Test fun anAppCannotPassAsTheOther() {
        // Gym's package claiming to be Run, and a Run package claiming to be Gym.
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.gymsupreme.dogfood")) { SiblingAllowlist.CERTS["app.gymsupreme"] })
        assertFalse(SiblingSignals.callerAllowed("gym", listOf("app.runsolo.dogfood")) { setOf(dogfood) })
        assertFalse(SiblingSignals.callerAllowed("other", listOf("app.runsolo.dogfood")) { setOf(dogfood) })
    }

    @Test fun everyPackageOfASharedUidMustPass() {
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.runsolo.dogfood", "com.example.evil")) { setOf(dogfood) })
    }

    @Test fun aSecondSignerIsNotWaveredThrough() {
        assertFalse(SiblingSignals.callerAllowed("run", listOf("app.runsolo.dogfood")) { setOf(dogfood, "11".repeat(32)) })
    }

    @Test fun theQueueKeepsOrderAcksAndIsBounded() {
        var now = 100L
        val q = SiblingQueue(File(tmp.root, "q"), max = 3) { now }
        val a = q.append("{\"a\":1}")
        val b = q.append("{\"b\":2}")
        assertTrue(b > a)
        assertEquals(listOf("{\"a\":1}", "{\"b\":2}"), q.peek().map { it.json })
        q.ack(a)
        assertEquals(listOf("{\"b\":2}"), q.peek().map { it.json })
        // Peek, then a new entry lands, then the ack: the new one survives.
        val seen = q.peek().last().seq
        val c = q.append("{\"c\":3}")
        q.ack(seen)
        assertEquals(listOf(c), q.peek().map { it.seq })
        now = 0
        for (i in 0 until 5) q.append("{\"n\":$i}")
        assertEquals(3, q.peek().size)
        assertEquals("{\"n\":4}", q.peek().last().json)
    }

    @Test fun aDamagedQueueLineIsSkippedNotFatal() {
        val f = File(tmp.root, "q2")
        f.writeText("garbage\n7\t{\"ok\":1}\n")
        assertEquals(listOf("{\"ok\":1}"), SiblingQueue(f).peek().map { it.json })
    }

    @Test fun implausibleTimesAreRefused() {
        val now = 1766040100L
        assertNull("future start", SiblingSignals.parse(extras(start = now + 1000), now))
        assertNull("future sent_at", SiblingSignals.parse(extras(sent = now + 1000), now))
        assertNull("a year long", SiblingSignals.parse(extras("end", start = 1L + 1000, end = 1000L + 366L * 86400, sent = 1766040001L), now))
        assertNotNull(SiblingSignals.parse(extras("start"), now))
    }

    /** A delete of a session that never ended (a discarded Gym workout) is valid. */
    @Test fun deleteNeedsNoEnd() {
        assertNotNull(SiblingSignals.parse(extras("delete")))
    }

    /** The fixture file is the contract: its case names and verdicts must be the ones tested above. */
    @Test fun fixtureCasesAreTheOnesTested() {
        val text = File("../../test/fixtures/sibling_signal_v1.json").readText()
        val cases = Regex("\"name\": \"([a-z_]+)\".*?\"valid\": (true|false)").findAll(text)
            .associate { it.groupValues[1] to it.groupValues[2].toBoolean() }
        assertEquals(
            mapOf(
                "run_start" to true, "run_end" to true, "gym_edit" to true, "run_delete" to true,
                "end_without_end_ts" to false, "end_before_start" to false,
                "bad_version" to false, "app_kind_mismatch" to false,
            ),
            cases,
        )
    }

    @Test fun separateQueueObjectsOnOneFileLoseNothingAcrossThreads() {
        val f = File(tmp.root, "q")
        val threads = (0 until 8).map { t ->
            Thread { repeat(20) { n -> SiblingQueue(f, max = 1000).append("{\"t\":$t,\"n\":$n}") } }
        }
        threads.forEach { it.start() }
        // An ack from another instance runs in the middle and must not drop appends.
        repeat(5) { SiblingQueue(f, max = 1000).ack(0) }
        threads.forEach { it.join() }
        assertEquals(160, SiblingQueue(f, max = 1000).peek().size)
    }
}
