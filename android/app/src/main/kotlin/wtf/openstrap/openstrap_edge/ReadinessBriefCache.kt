package wtf.openstrap.openstrap_edge

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * The readiness brief (contract: test/fixtures/readiness_brief_v1.json) as the
 * provider serves it. No Android types, so a JVM test runs all of it. Mirrors
 * lib/hs/readiness_brief.dart; keep the two in step.
 *
 * Dart writes the brief (from values the app already stored) through
 * [ReadinessBriefBridge]; [SiblingProvider] only reads it back to a verified
 * caller. Every field is checked on the way in and again on the way out, so a
 * damaged or hand-edited file is refused whole rather than half-served.
 */
object ReadinessBrief {
    /** A brief is a few hundred bytes; anything bigger is not one. */
    const val MAX_BYTES = 2048

    private val LONG_FIELDS = mapOf("as_of" to (1_000_000_000L..4_000_000_000L))
    private val INT_FIELDS = mapOf(
        "v" to (1..1),
        "derive_version" to (0..Int.MAX_VALUE),
        "recovery_pct" to (0..100),
        "sleep_min" to (0..1440),
        "sleep_debt_min" to (0..1440),
        "max_hr_used" to (100..230),
        "resting_hr" to (25..120),
        "score" to (0..100),
        "score_delta" to (-100..100),
        "score_parts" to (0..10),
        "score_of" to (1..10),
    )
    private val DOUBLE_FIELDS = setOf(
        "hrv_ms", "hrv_delta_pct", "strain_today", "strain_lo", "strain_hi",
    )
    private val REQUIRED = listOf("v", "as_of", "derive_version")
    private const val BOOL_FIELD = "illness_watch"
    private const val SCORE_DAY = "score_day"
    private val DAY_FIELDS = setOf("readiness_day", SCORE_DAY)
    private val DAY = Regex("^\\d{4}-\\d{2}-\\d{2}$")

    /** A real calendar day written yyyy-mm-dd. */
    private fun isDay(s: String): Boolean = DAY.matches(s) &&
        try { java.time.LocalDate.parse(s); true } catch (e: java.time.DateTimeException) { false }

    private fun int(v: Any?): Int? = when (v) {
        is Int -> v
        is Long -> if (v in Int.MIN_VALUE..Int.MAX_VALUE) v.toInt() else null
        else -> null
    }

    private fun long(v: Any?): Long? = when (v) {
        is Int -> v.toLong()
        is Long -> v
        else -> null
    }

    private fun double(v: Any?): Double? = when (v) {
        is Double -> v
        is Float -> v.toDouble()
        is Int -> v.toDouble()
        is Long -> v.toDouble()
        else -> null
    }.takeIf { it == null || it.isFinite() }

    /**
     * The brief in [fields] with every unknown key dropped and every value in
     * its contract type, or null when the contract refuses it: a missing or
     * unknown `v`, a missing `as_of` or `derive_version`, a number out of range,
     * not finite or of the wrong type, one end of the strain range alone, `lo`
     * above `hi`, or a resting rate that is not below the max rate.
     * An absent field stays absent (never 0 or false).
     */
    fun validate(fields: Map<String, Any?>): Map<String, Any>? {
        val out = LinkedHashMap<String, Any>()
        for (k in REQUIRED) if (fields[k] == null) return null
        for ((k, range) in LONG_FIELDS) {
            val raw = fields[k] ?: continue
            val v = long(raw) ?: return null
            if (v !in range) return null
            out[k] = v
        }
        for ((k, range) in INT_FIELDS) {
            val raw = fields[k] ?: continue
            val v = int(raw) ?: return null
            if (v !in range) return null
            out[k] = v
        }
        for (k in DOUBLE_FIELDS) {
            val raw = fields[k] ?: continue
            val v = double(raw) ?: return null
            val ok = when (k) {
                "hrv_ms" -> v > 0.0 && v <= 400.0
                "hrv_delta_pct" -> v >= -100.0 && v <= 300.0
                else -> v >= 0.0 && v <= 21.0
            }
            if (!ok) return null
            out[k] = v
        }
        fields[BOOL_FIELD]?.let { out[BOOL_FIELD] = it as? Boolean ?: return null }
        for (k in DAY_FIELDS) {
            val raw = fields[k] ?: continue
            out[k] = (raw as? String)?.takeIf(::isDay) ?: return null
        }
        val hasDay = SCORE_DAY in out
        val parts = out["score_parts"] as Int?
        val of = out["score_of"] as Int?
        if ("score" in out && !hasDay) return null
        if ("score_delta" in out && "score" !in out) return null
        if ((parts == null) != (of == null)) return null
        if (parts != null && of != null && (!hasDay || parts > of)) return null
        val lo = out["strain_lo"] as Double?
        val hi = out["strain_hi"] as Double?
        if ((lo == null) != (hi == null)) return null
        if (lo != null && hi != null && lo > hi) return null
        val max = out["max_hr_used"] as Int?
        val rest = out["resting_hr"] as Int?
        if (max != null && rest != null && rest >= max) return null
        // Keep a stable order: required first.
        val ordered = LinkedHashMap<String, Any>()
        for (k in REQUIRED) ordered[k] = out.getValue(k)
        for ((k, v) in out) if (k !in ordered) ordered[k] = v
        return ordered
    }

    /** `key=value` lines. Only ever called on a validated map. */
    fun encode(brief: Map<String, Any>): String = buildString {
        for ((k, v) in brief) append(k).append('=').append(v).append('\n')
    }

    /** The brief in [text], or null when it is too big, repeats a key, has a line
     *  that is not `key=value`, or fails [validate]. */
    fun decode(text: String): Map<String, Any>? {
        if (text.length > MAX_BYTES) return null
        val raw = HashMap<String, Any?>()
        for (line in text.split('\n')) {
            if (line.isEmpty()) continue
            val eq = line.indexOf('=')
            if (eq <= 0) return null
            val k = line.substring(0, eq)
            val s = line.substring(eq + 1)
            if (k in raw) return null
            val known = k in LONG_FIELDS || k in INT_FIELDS || k in DOUBLE_FIELDS || k == BOOL_FIELD || k in DAY_FIELDS
            val parsed: Any? = when {
                k in LONG_FIELDS -> s.toLongOrNull()
                k in INT_FIELDS -> s.toIntOrNull()
                k in DOUBLE_FIELDS -> s.toDoubleOrNull()
                k in DAY_FIELDS -> s
                k == BOOL_FIELD -> when (s) { "true" -> true; "false" -> false; else -> null }
                else -> null // an unknown key is dropped by validate
            }
            if (known && parsed == null) return null
            raw[k] = parsed
        }
        return validate(raw)
    }

    /**
     * What a call to `readiness_brief` answers. [callerAllowed] is the uid, package
     * and signing check, already done by the provider; when it failed, [read] is
     * never called (the caller is told nothing about what is cached).
     */
    fun reply(callerAllowed: Boolean, read: () -> Map<String, Any>?): Map<String, Any> {
        if (!callerAllowed) return mapOf("ok" to false, "reason" to "caller")
        val brief = try { read() } catch (e: Exception) { null }
            ?: return mapOf("ok" to false, "reason" to "none")
        return LinkedHashMap<String, Any>().apply {
            put("ok", true)
            putAll(brief)
        }
    }
}

/** The one file, replaced whole: a torn write leaves the old brief. */
class ReadinessBriefCache(private val file: File) {
    /** Writes [brief] (already validated). False when it does not fit or cannot be written. */
    fun write(brief: Map<String, Any>): Boolean = synchronized(LOCK) {
        val text = ReadinessBrief.encode(brief)
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.size > ReadinessBrief.MAX_BYTES) return false
        val tmp = File(file.path + ".tmp")
        try {
            FileOutputStream(tmp).use { out ->
                out.write(bytes)
                out.fd.sync()
            }
            try {
                Files.move(
                    tmp.toPath(), file.toPath(),
                    StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING,
                )
            } catch (e: java.nio.file.AtomicMoveNotSupportedException) {
                Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
            }
            true
        } catch (e: java.io.IOException) {
            tmp.delete()
            false
        }
    }

    /** The cached brief, or null when there is none or the file does not pass. */
    fun read(): Map<String, Any>? = synchronized(LOCK) {
        try {
            if (!file.isFile || file.length() > ReadinessBrief.MAX_BYTES) return null
            ReadinessBrief.decode(file.readText(Charsets.UTF_8))
        } catch (e: java.io.IOException) {
            null
        }
    }

    fun clear() = synchronized(LOCK) {
        File(file.path + ".tmp").delete()
        file.delete()
        Unit
    }

    companion object {
        /** Process-wide: the provider and the channel handler share the process. */
        private val LOCK = Any()
    }
}

/** Dart's end of the cache: `write` (a map of the brief's fields) and `clear`. */
object ReadinessBriefBridge {
    private const val CHANNEL = "openstrap/readiness_brief"
    // Lazy: a provider read in a process with no Dart never needs either.
    private val main by lazy { Handler(Looper.getMainLooper()) }
    private val io by lazy { java.util.concurrent.Executors.newSingleThreadExecutor() }

    fun cache(context: Context): ReadinessBriefCache =
        ReadinessBriefCache(File(context.applicationContext.filesDir, "readiness_brief.cache"))

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "write" -> {
                        val fields = (call.arguments as? Map<*, *>)
                            ?.entries?.mapNotNull { (k, v) -> (k as? String)?.let { it to v } }?.toMap()
                        val brief = fields?.let { ReadinessBrief.validate(it) }
                        if (brief == null) {
                            result.error("brief", "not a readiness brief", null)
                        } else {
                            io.execute {
                                // Always answer Dart: an unanswered call would leave its
                                // refresh waiting for good.
                                try {
                                    val ok = cache(app).write(brief)
                                    main.post { if (ok) result.success(null) else result.error("brief", "not written", null) }
                                } catch (e: Exception) {
                                    main.post { result.error("brief", e.message, null) }
                                }
                            }
                        }
                    }
                    "clear" -> io.execute {
                        try {
                            cache(app).clear()
                            main.post { result.success(null) }
                        } catch (e: Exception) {
                            main.post { result.error("brief", e.message, null) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
