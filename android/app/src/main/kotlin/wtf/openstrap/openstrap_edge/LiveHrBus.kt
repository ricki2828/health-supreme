package wtf.openstrap.openstrap_edge

/** Posts and cancels a delayed task; the Android side wraps a Handler. */
interface LiveHrScheduler {
    fun postDelayed(delayMs: Long, task: Runnable): Any
    fun cancel(token: Any)
}

/**
 * The live heart rate Health Supreme hands to a verified Run Supreme caller
 * (contract: test/fixtures/live_hr_v1.json). No Android types: the clock, the
 * scheduler and the "is Dart up" question are injected, so every decision here
 * runs in a plain JVM test.
 *
 * What it holds, all in memory and nothing persisted: ONE lease (the last
 * `live_start` wins), and the latest strap sample with the monotonic time it
 * was received at. A process restart therefore starts with no lease and no
 * sample, and Run must `live_start` again (it gets `reason:"lease"`).
 *
 * A lease unrenewed for [TTL_S] seconds is released two ways that agree: lazily,
 * on every call and every [isActive], so the answer is right without any timer;
 * and by a watchdog task re-armed on each renew, so the Dart stream owner is
 * turned off even when nobody calls. Releasing a lease also drops the sample, so a
 * later lease never sees a heart rate from before it.
 *
 * Thread safety: the provider calls in on Binder threads and Dart's channel on the
 * main thread. State changes under [lock]; [onLeaseChanged] runs OUTSIDE it (it
 * only has to say "look again", the receiver reads [isActive] when it runs), so a
 * slow or re-entrant callback cannot hold the Binder thread or deadlock.
 * Nothing here blocks, reads a disk or waits for Dart.
 *
 * [handle] never throws: anything unexpected is `reason:"payload"`.
 */
class LiveHrBus(
    /** Monotonic milliseconds (SystemClock.elapsedRealtime), never the wall clock. */
    private val clock: () -> Long,
    private val scheduler: LiveHrScheduler,
    /** True when a Dart engine is attached to answer for the strap. */
    private val engineUp: () -> Boolean,
    private val onLeaseChanged: () -> Unit,
) {
    companion object {
        const val TTL_S = 15
        const val HR_MIN = 30
        const val HR_MAX = 230
        const val LEASE_ID_MIN = 8
        const val LEASE_ID_MAX = 64
        /** A sample older than this no longer proves the strap is connected. */
        const val CONNECTED_MS = 5000L

        const val START = "live_start"
        const val HR = "live_hr"
        const val STOP = "live_stop"

        /** Only Run may hold a live-HR lease; Gym never gets live heart rate. */
        private val LIVE_APPS = setOf("run")
        private val STRAPS = setOf("connected", "searching", "off")
        private const val TTL_MS = TTL_S * 1000L

        fun isLeaseId(v: Any?): Boolean {
            if (v !is String || v.length < LEASE_ID_MIN || v.length > LEASE_ID_MAX) return false
            return v.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '_' || it == '-' }
        }

        private fun reject(reason: String): Map<String, Any?> = mapOf("ok" to false, "reason" to reason)
    }

    private val lock = Any()
    private var leaseId: String? = null
    private var renewedAt = 0L
    private var watchdog: Any? = null
    // Bumped on every renew, re-arm and release: a watchdog from an older generation exits.
    private var watchdogGen = 0L

    private var sampleHr = 0
    private var sampleAt = 0L
    private var sampleContact = false
    private var sampleBattery: Int? = null
    private var hasSample = false
    private var seq = -1L

    /** Dart's last word on the BLE link; only decides "searching" vs "off". */
    private var link = "off"

    /** Whether a lease is live right now (expires it first if it is due). */
    fun isActive(): Boolean {
        val changed: Boolean
        val active: Boolean
        synchronized(lock) {
            changed = expireLocked()
            active = leaseId != null
        }
        if (changed) onLeaseChanged()
        return active
    }

    /**
     * One provider call. [callerApps] is what Binder uid / package / signing cert
     * verified the caller as (decided by the provider before it read any extra);
     * [extras] holds only the three keys the contract allows.
     */
    fun handle(method: String, extras: Map<String, Any?>, callerApps: Set<String>): Map<String, Any?> {
        return try {
            handleInner(method, extras, callerApps)
        } catch (e: Exception) {
            reject("payload")
        }
    }

    private fun handleInner(method: String, extras: Map<String, Any?>, callerApps: Set<String>): Map<String, Any?> {
        val changed: Boolean
        val reply: Map<String, Any?>
        synchronized(lock) {
            if (method != START && method != HR && method != STOP) return reject("payload")
            // A caller that is not a verified Run learns nothing and changes nothing.
            if (callerApps.none { it in LIVE_APPS }) return reject("caller")
            val before = leaseId != null
            // Once, here: a lease that ran out before this call is released (and Dart
            // told) even when the same call starts a new one.
            val expired = expireLocked()
            reply = when (method) {
                START -> start(extras, callerApps)
                HR -> hr(extras, callerApps)
                else -> stop(extras, callerApps)
            }
            changed = expired || (leaseId != null) != before
        }
        if (changed) onLeaseChanged()
        return reply
    }

    private fun start(extras: Map<String, Any?>, callerApps: Set<String>): Map<String, Any?> {
        val app = extras["app"] as? String ?: return reject("payload")
        // The claim must be an app this caller is verified as AND one allowed live HR.
        if (app !in callerApps || app !in LIVE_APPS) return reject("caller")
        val id = extras["lease_id"]
        if (!isLeaseId(id)) return reject("payload")
        if (extras["want"] != "hr") return reject("payload")
        leaseId = id as String
        renewLocked()
        return mapOf(
            "ok" to true, "v" to 1,
            "state" to if (engineUp()) "streaming" else "engine_down",
            "ttl_s" to TTL_S,
        )
    }

    private fun hr(extras: Map<String, Any?>, callerApps: Set<String>): Map<String, Any?> {
        val id = extras["lease_id"]
        if (!isLeaseId(id)) return reject("payload")
        if (id != leaseId) return reject("lease")
        renewLocked()
        val out = LinkedHashMap<String, Any?>()
        out["ok"] = true
        out["v"] = 1
        out["seq"] = if (seq < 0) 0L else seq
        if (hasSample) {
            // The true age, from the time HS received it: never refreshed by a call.
            val age = clock() - sampleAt
            out["hr_bpm"] = sampleHr
            out["age_ms"] = if (age < 0) 0L else age
            out["contact"] = sampleContact
            sampleBattery?.let { out["battery_pct"] = it }
        }
        out["strap"] = strapLocked()
        return out
    }

    private fun stop(extras: Map<String, Any?>, callerApps: Set<String>): Map<String, Any?> {
        val id = extras["lease_id"]
        if (!isLeaseId(id)) return reject("payload")
        if (id != leaseId) return reject("lease")
        releaseLocked()
        return mapOf("ok" to true, "v" to 1, "state" to if (engineUp()) "streaming" else "engine_down")
    }

    private fun strapLocked(): String {
        // Dart's word that the link is gone beats a sample that is still recent.
        if (!engineUp() || link == "off") return "off"
        if (hasSample && clock() - sampleAt <= CONNECTED_MS) return "connected"
        return "searching"
    }

    /**
     * A new strap sample from Dart. Kept only while a lease is live; a heart rate
     * outside the contract range is not a sample at all (no seq, nothing stored).
     * Returns whether a lease is live, so Dart learns the lease ended without a
     * notify. Stamped with the receive time here, never taken from the caller.
     */
    fun putSample(hr: Int, contact: Boolean, batteryPct: Int?): Boolean {
        val changed: Boolean
        val active: Boolean
        synchronized(lock) {
            changed = expireLocked()
            active = leaseId != null
            if (active && hr in HR_MIN..HR_MAX) {
                seq += 1
                sampleHr = hr
                sampleAt = clock()
                sampleContact = contact
                sampleBattery = if (batteryPct != null && batteryPct in 0..100) batteryPct else null
                hasSample = true
            }
        }
        if (changed) onLeaseChanged()
        return active
    }

    /** Dart's view of the BLE link: "connected", "searching" or "off". Others are ignored. */
    fun setLink(strap: String) {
        if (strap in STRAPS) synchronized(lock) { link = strap }
    }

    /** Ends the lease now (teardown, reset, wipe). Idempotent. */
    fun release() {
        val changed: Boolean
        synchronized(lock) {
            val before = leaseId != null
            releaseLocked()
            changed = before
        }
        if (changed) onLeaseChanged()
    }

    // ---- under [lock] ----

    private fun renewLocked() {
        renewedAt = clock()
        watchdog?.let { scheduler.cancel(it) }
        val gen = ++watchdogGen
        watchdog = scheduler.postDelayed(TTL_MS, Runnable { onWatchdog(gen) })
    }

    private fun onWatchdog(gen: Long) {
        val changed: Boolean
        synchronized(lock) {
            // A renew or release already replaced this task (its cancel came too late).
            if (gen != watchdogGen) return
            changed = expireLocked()
            // Fired early (a renew landed as it ran): wait out what is left.
            if (leaseId != null) {
                val left = TTL_MS - (clock() - renewedAt)
                val next = ++watchdogGen
                watchdog = scheduler.postDelayed(if (left < 1) 1 else left, Runnable { onWatchdog(next) })
            }
        }
        if (changed) onLeaseChanged()
    }

    /** Releases the lease if it is due. True when that changed anything. */
    private fun expireLocked(): Boolean {
        if (leaseId == null || clock() - renewedAt < TTL_MS) return false
        releaseLocked()
        return true
    }

    private fun releaseLocked() {
        leaseId = null
        watchdogGen++
        watchdog?.let { scheduler.cancel(it) }
        watchdog = null
        hasSample = false
        sampleBattery = null
    }
}
