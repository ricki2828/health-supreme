package wtf.openstrap.openstrap_edge

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Dart's end of [SiblingQueue]: `peek` returns what the provider accepted,
 * `ack` removes what Dart has stored. [poke] tells a running Dart side there is
 * something new; it never starts an engine (a cold start drains on launch).
 */
object SiblingBridge {
    private const val CHANNEL = "openstrap/sibling_signals"
    private val main = Handler(Looper.getMainLooper())

    fun queue(context: Context): SiblingQueue =
        SiblingQueue(File(context.applicationContext.filesDir, "sibling_signals.q"))

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "peek" -> result.success(
                        queue(app).peek().map { mapOf("seq" to it.seq, "json" to it.json) },
                    )
                    "ack" -> {
                        val seq = (call.argument<Number>("seq") ?: 0).toLong()
                        queue(app).ack(seq)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    fun poke(context: Context) {
        val engine = FlutterEngineCache.getInstance().get(EdgeApplication.ENGINE_ID) ?: return
        main.post {
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).invokeMethod("poke", null)
        }
    }
}
