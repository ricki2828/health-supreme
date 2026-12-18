package wtf.openstrap.openstrap_edge

import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * healthsupreme:// links (contract: deep_links_v1). This only carries the URL of
 * a VIEW intent to Dart; lib/hs/deep_link.dart validates and routes it, and a
 * link opens a screen and nothing more. The newest URL waits here until Dart
 * takes it, so a cold start's link is not lost and nothing is replayed.
 */
/** The newest link waiting for Dart, dropped after [ttlMs] (a link that came
 *  while onboarding showed must not fire minutes later). Pure, for the JVM test. */
class PendingLink(private val ttlMs: Long, private val clock: () -> Long) {
    private var link: String? = null
    private var at = 0L

    @Synchronized fun offer(uri: String) { link = uri; at = clock() }

    /** The waiting link if it is still fresh; either way nothing waits after. */
    @Synchronized fun take(): String? {
        val l = link
        link = null
        return if (l != null && clock() - at in 0..ttlMs) l else null
    }

    @Synchronized fun clear() { link = null }
}

object DeepLinkBridge {
    private const val CHANNEL = "openstrap/deep_link"
    const val SCHEME = "healthsupreme"
    /** Longer than any link of ours; the Dart side applies the same cap. */
    const val MAX_LENGTH = 2048

    /** Long enough for a cold start, short enough that onboarding cannot replay it. */
    const val TTL_MS = 60_000L

    private val pending = PendingLink(TTL_MS) { android.os.SystemClock.elapsedRealtime() }

    /** Whether a VIEW intent carries one of our links. Pure, for the JVM test. */
    fun acceptable(action: String?, scheme: String?, uri: String?, flags: Int = 0): Boolean =
        !fromHistory(flags) && action == Intent.ACTION_VIEW && scheme.equals(SCHEME, ignoreCase = true) && uri != null &&
            uri.length <= MAX_LENGTH && uri.startsWith("$SCHEME:", ignoreCase = true)

    /** Reopened from Recents: Android re-delivers the task's first intent, and an
     *  old link must not open its screen again. Pure, for the JVM test. */
    fun fromHistory(flags: Int): Boolean =
        (flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0

    /** Remembers [intent]'s link when it is ours. True when it did. */
    fun offer(intent: Intent?): Boolean {
        val data = intent?.data ?: return false
        val s = data.toString()
        if (!acceptable(intent.action, data.scheme, s, intent.flags)) return false
        pending.offer(s)
        return true
    }

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> result.success(pending.take())
                    // "Delete everything": a link still waiting is dropped.
                    "clear" -> {
                        pending.clear()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Tells a running Dart side there is a link to take. No-op before it listens. */
    fun poke(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).invokeMethod("poke", null)
    }
}
