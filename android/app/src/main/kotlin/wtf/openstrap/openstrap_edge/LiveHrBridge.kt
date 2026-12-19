package wtf.openstrap.openstrap_edge

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/**
 * Android's end of [LiveHrBus]: the process-wide bus the provider calls, and the
 * `openstrap/live_hr` channel Dart uses to learn about the lease and to hand over
 * strap samples.
 *
 * Dart -> native: `lease` (is one live now), `sample` {hr, contact, battery} (reply:
 * is a lease still live), `link` {strap}, `release`. Native -> Dart: `leaseChanged`
 * (bool), sent only when an engine is already cached; it never starts one. A cold
 * Dart asks `lease` when it attaches, so a missed notify cannot leave the stream
 * owner stuck on or off.
 */
object LiveHrBridge {
    private const val CHANNEL = "openstrap/live_hr"
    private val main by lazy { Handler(Looper.getMainLooper()) }

    // True once a Dart engine has registered the channel; read on Binder threads.
    @Volatile private var engineUp = false

    val bus: LiveHrBus by lazy {
        LiveHrBus(
            clock = { SystemClock.elapsedRealtime() },
            scheduler = object : LiveHrScheduler {
                override fun postDelayed(delayMs: Long, task: Runnable): Any {
                    main.postDelayed(task, delayMs)
                    return task
                }
                override fun cancel(token: Any) = main.removeCallbacks(token as Runnable)
            },
            engineUp = { engineUp },
            onLeaseChanged = { notifyDart() },
        )
    }

    fun register(engine: FlutterEngine, @Suppress("UNUSED_PARAMETER") context: Context) {
        engineUp = true
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "lease" -> result.success(bus.isActive())
                        "sample" -> {
                            val hr = (call.argument<Number>("hr"))?.toInt()
                            val contact = call.argument<Boolean>("contact")
                            val battery = (call.argument<Number>("battery"))?.toInt()
                            if (hr == null || contact == null) result.success(bus.isActive())
                            else result.success(bus.putSample(hr, contact, battery))
                        }
                        "link" -> {
                            call.argument<String>("strap")?.let { bus.setLink(it) }
                            result.success(null)
                        }
                        "release" -> {
                            bus.release()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("live_hr", e.message, null)
                }
            }
    }

    /** Tells a running Dart side to look again; reads the state when it runs, so
     *  a burst of changes ends with the right answer. Never starts an engine. */
    private fun notifyDart() {
        main.post {
            val engine = FlutterEngineCache.getInstance().get(EdgeApplication.ENGINE_ID) ?: return@post
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                .invokeMethod("leaseChanged", bus.isActive())
        }
    }
}
