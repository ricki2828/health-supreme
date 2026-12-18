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
object DeepLinkBridge {
    private const val CHANNEL = "openstrap/deep_link"
    const val SCHEME = "healthsupreme"
    /** Longer than any link of ours; the Dart side applies the same cap. */
    const val MAX_LENGTH = 2048

    @Volatile
    private var pending: String? = null

    /** Whether a VIEW intent carries one of our links. Pure, for the JVM test. */
    fun acceptable(action: String?, scheme: String?, uri: String?, flags: Int = 0): Boolean =
        !fromHistory(flags) && action == Intent.ACTION_VIEW && scheme == SCHEME && uri != null &&
            uri.length <= MAX_LENGTH && uri.startsWith("$SCHEME:")

    /** Reopened from Recents: Android re-delivers the task's first intent, and an
     *  old link must not open its screen again. Pure, for the JVM test. */
    fun fromHistory(flags: Int): Boolean =
        (flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0

    /** Remembers [intent]'s link when it is ours. True when it did. */
    fun offer(intent: Intent?): Boolean {
        val data = intent?.data ?: return false
        val s = data.toString()
        if (!acceptable(intent.action, data.scheme, s, intent.flags)) return false
        pending = s
        return true
    }

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        val p = pending
                        pending = null
                        result.success(p)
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
