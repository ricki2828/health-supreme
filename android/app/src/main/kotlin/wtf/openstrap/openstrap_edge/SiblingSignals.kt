package wtf.openstrap.openstrap_edge

/** A signal that passed [SiblingSignals.parse]. */
data class SiblingSignal(
    val app: String,
    val id: String,
    val event: String,
    val kind: String,
    val startTs: Long,
    val endTs: Long?,
    val sentAt: Long,
) {
    /** One JSON object, built by hand: every field is already validated, and
     *  org.json is not available to JVM unit tests. */
    fun toJson(): String = buildString {
        append("{\"v\":1,\"app\":\"").append(app).append("\",\"id\":\"").append(id)
        append("\",\"event\":\"").append(event).append("\",\"kind\":\"").append(kind)
        append("\",\"start_ts\":").append(startTs)
        if (endTs != null) append(",\"end_ts\":").append(endTs)
        append(",\"sent_at\":").append(sentAt).append('}')
    }
}

/** The caller and payload checks of SiblingProvider, with no Android types so a
 *  JVM test can run them. Mirrors lib/hs/sibling_signal.dart. */
object SiblingSignals {
    private val ID = Regex("^[A-Za-z0-9_-]{8,64}$")
    private val EVENTS = setOf("start", "end", "edit", "delete")
    const val SKEW_SEC = 300L
    const val MAX_SESSION_SEC = 24L * 3600

    private fun long(extras: Map<String, Any?>, key: String): Long? = when (val v = extras[key]) {
        is Int -> v.toLong()
        is Long -> v
        else -> null
    }

    /** Null for anything the contract does not allow. */
    fun parse(extras: Map<String, Any?>, nowSec: Long = System.currentTimeMillis() / 1000): SiblingSignal? {
        if (long(extras, "v") != 1L) return null
        val app = extras["app"] as? String ?: return null
        val kind = extras["kind"] as? String ?: return null
        val id = extras["id"] as? String ?: return null
        val event = extras["event"] as? String ?: return null
        if ((app != "run" && app != "gym") || kind != app) return null
        if (!ID.matches(id) || event !in EVENTS) return null
        val start = long(extras, "start_ts") ?: return null
        val sent = long(extras, "sent_at") ?: return null
        if (start <= 0 || sent <= 0) return null
        val hasEnd = extras["end_ts"] != null
        val end = long(extras, "end_ts")
        if (hasEnd && end == null) return null
        if (event == "start" && hasEnd) return null
        if (event == "end" && !hasEnd) return null
        if (end != null && end <= start) return null
        // Plausible only (mirrors lib/hs/sibling_signal.dart).
        if (start > nowSec + SKEW_SEC || sent > nowSec + SKEW_SEC) return null
        if (end != null && (end > nowSec + SKEW_SEC || end - start > MAX_SESSION_SEC)) return null
        return SiblingSignal(app, id, event, kind, start, end, sent)
    }

    /** [pkg] is [prefix] or lies under it (`app.runsolo.dogfood`, not `app.runsolox`). */
    fun underPrefix(pkg: String, prefix: String): Boolean = pkg == prefix || pkg.startsWith("$prefix.")

    /**
     * Whether a caller that says it is [app] may be believed. [packages] are the
     * packages of the calling uid; [certsOf] their signing cert digests (null:
     * unreadable). Every package of the uid must pass, so a shared uid cannot
     * carry an unknown package in behind a known one.
     */
    fun callerAllowed(
        app: String,
        packages: List<String>,
        prefixes: Map<String, List<String>> = SiblingAllowlist.PREFIXES,
        certs: Map<String, Set<String>> = SiblingAllowlist.CERTS,
        certsOf: (String) -> Set<String>?,
    ): Boolean {
        val allowedPrefixes = prefixes[app] ?: return false
        if (packages.isEmpty()) return false
        return packages.all { pkg ->
            val prefix = allowedPrefixes.firstOrNull { underPrefix(pkg, it) } ?: return@all false
            val allowed = certs[prefix] ?: return@all false
            val have = certsOf(pkg) ?: return@all false
            have.isNotEmpty() && allowed.containsAll(have)
        }
    }
}
