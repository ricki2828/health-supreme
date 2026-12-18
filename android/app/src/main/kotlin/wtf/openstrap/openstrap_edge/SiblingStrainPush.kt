package wtf.openstrap.openstrap_edge

import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Health Supreme's side of the strain push (contract: session_strain_v1.json).
 * Dart scores the window and builds the values; this calls the sibling's
 * caller-checked provider, `content://<pkg>.hs`, method `session_strain`. It
 * never throws into Dart: every outcome is one of the [Result] names.
 *
 * The package list is the only place a call can go, and matches the manifest
 * `<queries>`. Debug builds are not in it.
 */
object SiblingStrainPush {
    const val CHANNEL = "openstrap/sibling_strain"
    const val METHOD = "session_strain"

    /** Run and Gym, play and dogfood. Same list as `kHsStrainTargets` in Dart. */
    val TARGETS: Set<String> = linkedSetOf(
        "app.runsupreme",
        "app.runsolo.dogfood",
        "app.gymsupreme",
        "app.gymsupreme.dogfood",
    )

    /** Names the Dart `HsStrainResult` enum reads. */
    object Result {
        const val SENT = "sent"
        const val NOT_INSTALLED = "notInstalled"
        const val REJECTED_CALLER = "rejectedCaller"
        const val REJECTED_PAYLOAD = "rejectedPayload"
        const val ERROR = "error"
    }

    // Lazy: the pure helpers above are unit-tested on the JVM, where Looper is not there.
    private val main by lazy { Handler(Looper.getMainLooper()) }
    private val io by lazy { java.util.concurrent.Executors.newSingleThreadExecutor() }

    fun authority(pkg: String): String = "$pkg.hs"

    /**
     * The extras with the types the receivers read: a Dart channel hands over
     * Int for anything that fits 32 bits, and the contract says long for the
     * timestamps. Null when a field is missing or of the wrong kind.
     */
    fun typedExtras(raw: Map<*, *>): Map<String, Any>? {
        fun num(k: String): Number? = raw[k] as? Number
        val out = LinkedHashMap<String, Any>()
        out["v"] = (num("v") ?: return null).toInt()
        out["app"] = (raw["app"] as? String) ?: return null
        out["id"] = (raw["id"] as? String) ?: return null
        out["start_ts"] = (num("start_ts") ?: return null).toLong()
        out["end_ts"] = (num("end_ts") ?: return null).toLong()
        out["strain"] = (num("strain") ?: return null).toDouble()
        out["covered"] = (num("covered") ?: return null).toDouble()
        num("avg_hr")?.let { out["avg_hr"] = it.toInt() }
        out["final"] = (raw["final"] as? Boolean) ?: return null
        out["scored_at"] = (num("scored_at") ?: return null).toLong()
        out["sent_at"] = (num("sent_at") ?: return null).toLong()
        return out
    }

    /** The provider's reply (`ok`, `reason`) as one of the [Result] names. */
    fun classify(ok: Boolean?, reason: String?): String = when {
        ok == true -> Result.SENT
        ok == false && reason == "caller" -> Result.REJECTED_CALLER
        ok == false && reason == "payload" -> Result.REJECTED_PAYLOAD
        else -> Result.ERROR
    }

    private fun bundleOf(extras: Map<String, Any>): Bundle {
        val b = Bundle()
        for ((k, v) in extras) when (v) {
            is Int -> b.putInt(k, v)
            is Long -> b.putLong(k, v)
            is Double -> b.putDouble(k, v)
            is Boolean -> b.putBoolean(k, v)
            is String -> b.putString(k, v)
        }
        return b
    }

    /**
     * Installed means the package really owns its `.hs` provider: an older build
     * without it, or another app declaring that authority, is not a target.
     */
    fun installed(context: Context): List<String> =
        TARGETS.filter { ownsProvider(context.packageManager, it) }

    private fun ownsProvider(pm: PackageManager, pkg: String): Boolean = try {
        pm.resolveContentProvider(authority(pkg), 0)?.packageName == pkg
    } catch (_: Exception) {
        false
    }

    @Suppress("DEPRECATION")
    fun push(context: Context, pkg: String, raw: Map<*, *>): String {
        if (pkg !in TARGETS) return Result.ERROR
        val extras = typedExtras(raw) ?: return Result.ERROR
        if (!ownsProvider(context.packageManager, pkg)) return Result.NOT_INSTALLED
        return try {
            val auth = authority(pkg)
            val bundle = bundleOf(extras)
            val resolver = context.contentResolver
            // The Uri overload exists from API 11 (the authority-string one is API 29).
            val reply: Bundle? = resolver.call(Uri.parse("content://$auth"), METHOD, null, bundle)
            // null: the provider is not there (older build, or disabled).
            if (reply == null) Result.NOT_INSTALLED
            else classify(
                if (reply.containsKey("ok")) reply.getBoolean("ok") else null,
                reply.getString("reason"),
            )
        } catch (_: IllegalArgumentException) {
            // No provider under that authority.
            Result.NOT_INSTALLED
        } catch (_: SecurityException) {
            Result.NOT_INSTALLED
        } catch (_: Throwable) {
            // Includes a linkage Error: the channel must always be answered.
            Result.ERROR
        }
    }

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "installed" -> io.execute {
                    val out = try { installed(app) } catch (_: Throwable) { emptyList() }
                    main.post { result.success(out) }
                }
                "pushStrain" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    val extras = call.argument<Map<*, *>>("extras") ?: emptyMap<String, Any>()
                    io.execute {
                        val out = try { push(app, pkg, extras) } catch (_: Throwable) { Result.ERROR }
                        main.post { result.success(out) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
