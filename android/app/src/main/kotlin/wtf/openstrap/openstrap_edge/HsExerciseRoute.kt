package wtf.openstrap.openstrap_edge

import android.content.Context
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.contracts.ExerciseRouteRequestContract
import androidx.health.connect.client.records.ExerciseRoute
import androidx.health.connect.client.records.ExerciseRouteResult
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.lifecycle.Lifecycle
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Health Supreme: one exercise session's GPS route from Health Connect.
 * "read" never shows anything; "ask" shows the system's one-route consent
 * dialog and is called only while that session is open on screen. Coordinates
 * are returned to Dart and never logged. Dart side: lib/hs/watch_route.dart.
 */
object HsExerciseRoute {
    private const val CHANNEL = "hs/route"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var pending: MethodChannel.Result? = null
    private var launcher: ActivityResultLauncher<String>? = null

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val id = call.argument<String>("id")
                when {
                    id.isNullOrEmpty() -> result.success(state("error"))
                    call.method == "read" -> scope.launch { result.success(read(app, id)) }
                    call.method == "ask" -> ask(id, result)
                    else -> result.notImplemented()
                }
            }
    }

    /** The Activity is going: an unanswered request counts as not asked. */
    fun cancel() = finish(state("busy"))

    private fun state(name: String): Map<String, Any?> = mapOf("state" to name)

    private fun data(route: ExerciseRoute): Map<String, Any?> = mapOf(
        "state" to "data",
        "points" to route.route.map {
            listOf(it.time.toEpochMilli(), it.latitude, it.longitude, it.horizontalAccuracy?.inMeters)
        },
    )

    @Suppress("TooGenericExceptionCaught")
    private suspend fun read(context: Context, id: String): Map<String, Any?> = try {
        if (HealthConnectClient.getSdkStatus(context) != HealthConnectClient.SDK_AVAILABLE) {
            state("error")
        } else {
            val client = HealthConnectClient.getOrCreate(context)
            val record = client.readRecord(ExerciseSessionRecord::class, id).record
            when (val route = record.exerciseRouteResult) {
                is ExerciseRouteResult.Data -> data(route.exerciseRoute)
                is ExerciseRouteResult.ConsentRequired -> state("consent")
                else -> state("none")
            }
        }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        state("error")
    }

    @Suppress("TooGenericExceptionCaught")
    private fun ask(id: String, result: MethodChannel.Result) {
        val activity = CompanionBridge.currentActivity as? ComponentActivity
        // Only in front: a launch from a stopped Activity can be dropped silently.
        if (activity == null || pending != null ||
            !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        ) {
            result.success(state("busy"))
            return
        }
        pending = result
        try {
            // Registered on the registry itself: allowed after the Activity has started.
            // One key per session: an answer left over from a killed process can
            // only ever reach the session it was asked for.
            val request = activity.activityResultRegistry.register(
                "hs_exercise_route_$id",
                ExerciseRouteRequestContract(),
            ) { route -> finish(if (route == null) state("declined") else data(route)) }
            if (pending == null) {
                request.unregister() // register() handed over that held answer
                return
            }
            launcher = request
            request.launch(id)
        } catch (e: Exception) {
            finish(state("error"))
        }
    }

    private fun finish(reply: Map<String, Any?>) {
        launcher?.unregister()
        launcher = null
        pending?.success(reply)
        pending = null
    }
}
