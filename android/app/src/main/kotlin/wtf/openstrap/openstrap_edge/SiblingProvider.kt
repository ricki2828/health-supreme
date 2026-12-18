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
 * Run Supreme and Gym Supreme call this when a session starts, ends, changes or
 * is deleted, so Health Supreme does not ask "was that a workout?" about a
 * session they already recorded. `ContentResolver.call(content://AUTHORITY,
 * "sibling_session", null, extras)`; contract: test/fixtures/sibling_signal_v1.json.
 *
 * It is exported because another app must be able to call it. That is safe
 * because nothing is trusted from the caller but the payload's shape: the
 * caller's own uid is read from Binder (not from the payload), mapped to its
 * packages, and each package must match the claimed app's name prefix AND be
 * signed by an allowlisted certificate ([SiblingAllowlist]); anything else is
 * refused before the payload is looked at. All it does is append a validated,
 * bounded record to [SiblingQueue]; it reads nothing back to the caller, and
 * query/insert/update/delete do nothing. Starting this process for the call is
 * how it works while Health Supreme is closed.
 */
class SiblingProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    @Suppress("DEPRECATION")
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        if (method != METHOD) return null
        val ctx = context ?: return reject("caller")
        val uid = Binder.getCallingUid()
        if (uid == Process.myUid()) return reject("caller")
        val map = HashMap<String, Any?>()
        if (extras != null) {
            for (key in extras.keySet()) map[key] = extras.get(key)
        }
        // The claimed app only picks which prefixes to test; a lie fails the test.
        val claimed = map["app"] as? String ?: return reject("caller")
        val pm = ctx.packageManager
        val packages = pm.getPackagesForUid(uid)?.toList().orEmpty()
        if (!SiblingSignals.callerAllowed(claimed, packages) { certDigests(pm, it) }) {
            return reject("caller")
        }
        val signal = SiblingSignals.parse(map) ?: return reject("payload")
        return try {
            SiblingBridge.queue(ctx).append(signal.toJson())
            SiblingBridge.poke(ctx)
            Bundle().apply { putBoolean("ok", true) }
        } catch (e: java.io.IOException) {
            reject("payload")
        }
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
    }
}
