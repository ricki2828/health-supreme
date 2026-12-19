package wtf.openstrap.openstrap_edge

import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.os.Process
import java.security.MessageDigest

/**
 * Run Supreme and Gym Supreme call this. Methods, all
 * `ContentResolver.call(content://AUTHORITY, <method>, null, extras)`:
 *
 *  - `sibling_session` (contract: test/fixtures/sibling_signal_v1.json): a session
 *    started, ended, changed or was deleted, so Health Supreme does not ask "was
 *    that a workout?" about one they already recorded. Write-only: it appends a
 *    validated, bounded record to [SiblingQueue] and replies `{ok}`.
 *  - `readiness_brief` (contract: test/fixtures/readiness_brief_v1.json): returns
 *    to a VERIFIED caller the cached readiness brief Health Supreme's Dart side
 *    last wrote to its own files ([ReadinessBriefCache]): recovery, HRV, sleep,
 *    today's strain and target range, sleep debt, illness watch flag and resting
 *    heart rate, each only when known (max heart rate is in the contract but not
 *    served yet). It computes nothing, wakes no Dart, reads nothing
 *    from the caller's Bundle, and replies `{ok:false, reason:"none"}` when there
 *    is no valid brief.
 *  - `live_start` / `live_hr` / `live_stop` (contract: test/fixtures/live_hr_v1.json):
 *    returns to a verified RUN caller (never Gym) the strap's latest live heart rate,
 *    from memory ([LiveHrBus]): one 1 Hz-polled lease that HS itself releases when it
 *    is not renewed. It reads only lease_id, app and want from the caller's Bundle,
 *    echoes none of them, wakes no Dart, starts no Bluetooth work, persists nothing.
 *    A caller that is not a verified Run is refused before any extra is read.
 *
 *  The brief and the live heart rate are the only calls that return Health Supreme
 *  data, and only to a verified caller; everything else is write-only.
 *
 * It is exported because another app must be able to call it. That is safe
 * because nothing is trusted from the caller but the payload's shape: the
 * caller's own uid is read from Binder (not from the payload), mapped to its
 * packages, and each package must match the claimed app's name prefix AND be
 * signed by an allowlisted certificate ([SiblingAllowlist]); anything else is
 * refused (`reason: "caller"`) before the payload is looked at or the cache is
 * opened. query/insert/update/delete do nothing. Starting this process for the
 * call is how it works while Health Supreme is closed.
 */
class SiblingProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    @Suppress("DEPRECATION")
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        if (method == READINESS_METHOD) return readinessBrief()
        if (method == LIVE_START || method == LIVE_HR || method == LIVE_STOP) return liveHr(method, extras)
        if (method != METHOD) return null
        val ctx = context ?: return reject("caller")
        val allowed = verifiedApps(ctx)
        if (allowed.isEmpty()) return reject("caller")
        val map = HashMap<String, Any?>()
        try {
            if (extras != null) {
                for (key in extras.keySet()) map[key] = extras.get(key)
            }
        } catch (e: RuntimeException) {
            return reject("payload")
        }
        // The claimed app must be one this caller is verified as.
        val claimed = map["app"] as? String ?: return reject("payload")
        if (claimed !in allowed) return reject("caller")
        val signal = SiblingSignals.parse(map) ?: return reject("payload")
        return try {
            SiblingBridge.queue(ctx).append(signal.toJson())
            SiblingBridge.poke(ctx)
            Bundle().apply { putBoolean("ok", true) }
        } catch (e: java.io.IOException) {
            reject("storage")
        }
    }

    /**
     * live_start / live_hr / live_stop (contract: test/fixtures/live_hr_v1.json). The
     * caller is verified FIRST and a caller that is not a verified Run is refused
     * (`reason:"caller"`, no lease change) before a single extra is read. Then only
     * lease_id, app and want are read, each by name, and [LiveHrBus] decides. Never
     * throws and never waits on Dart or the disk: it answers from memory.
     */
    @Suppress("DEPRECATION")
    private fun liveHr(method: String, extras: Bundle?): Bundle {
        val ctx = context ?: return reject("caller")
        val allowed = verifiedApps(ctx)
        if ("run" !in allowed) return reject("caller")
        val read = HashMap<String, Any?>()
        try {
            if (extras != null) {
                for (key in LIVE_KEYS) read[key] = extras.get(key)
            }
        } catch (e: RuntimeException) {
            return reject("payload")
        }
        return toBundle(LiveHrBridge.bus.handle(method, read, allowed))
    }

    private fun toBundle(reply: Map<String, Any?>): Bundle = Bundle().apply {
        for ((k, v) in reply) when (v) {
            is Boolean -> putBoolean(k, v)
            is Int -> putInt(k, v)
            is Long -> putLong(k, v)
            is Double -> putDouble(k, v)
            is String -> putString(k, v)
        }
    }

    /** The apps this call's caller is verified as; empty when it is none. Decided
     *  from Binder's uid and the signing certs, before any payload is read. */
    @Suppress("DEPRECATION")
    private fun verifiedApps(ctx: android.content.Context): Set<String> {
        val uid = Binder.getCallingUid()
        if (uid == Process.myUid()) return emptySet()
        val pm = ctx.packageManager
        var packages = pm.getPackagesForUid(uid)?.toList().orEmpty()
        // Where Android names the calling package, it must be one of the uid's (every
        // package of the uid is still checked below).
        callingPackage?.let { cp -> if (cp !in packages) packages = emptyList() }
        return SiblingAllowlist.PREFIXES.keys.filter {
            SiblingSignals.callerAllowed(it, packages) { pkg -> certDigests(pm, pkg) }
        }.toSet()
    }

    /** The cached brief for a verified caller. Nothing else is read or run. */
    private fun readinessBrief(): Bundle {
        val ctx = context
        val allowed = ctx != null && verifiedApps(ctx).isNotEmpty()
        val reply = ReadinessBrief.reply(allowed) { ReadinessBriefBridge.cache(ctx!!).read() }
        return toBundle(reply)
    }

    private fun reject(reason: String) = Bundle().apply {
        putBoolean("ok", false)
        putString("reason", reason)
    }

    @Suppress("DEPRECATION")
    private fun certDigests(pm: PackageManager, pkg: String): Set<String>? = try {
        val sigs = if (Build.VERSION.SDK_INT >= 28) {
            pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo?.apkContentsSigners
        } else {
            pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES).signatures
        }
        sigs?.map { sig ->
            MessageDigest.getInstance("SHA-256").digest(sig.toByteArray())
                .joinToString("") { "%02x".format(it) }
        }?.toSet()
    } catch (e: PackageManager.NameNotFoundException) {
        null
    }

    // A call-only provider: no data is served.
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?,
                        selectionArgs: Array<out String>?): Int = 0

    companion object {
        const val AUTHORITY = "xyz.taiaroa.healthsupreme.siblings"
        const val METHOD = "sibling_session"
        const val READINESS_METHOD = "readiness_brief"
        const val LIVE_START = "live_start"
        const val LIVE_HR = "live_hr"
        const val LIVE_STOP = "live_stop"
        private val LIVE_KEYS = listOf("lease_id", "app", "want")
    }
}
