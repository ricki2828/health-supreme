package wtf.openstrap.openstrap_edge

/** Posts and cancels a delayed task; the Android side wraps a Handler. */
interface LiveHrScheduler {
    fun postDelayed(delayMs: Long, task: Runnable): Any
    fun cancel(token: Any)
}

/** STUB (red commit): replaced by the real implementation. */
class LiveHrBus(
    private val clock: () -> Long,
    private val scheduler: LiveHrScheduler,
    private val engineUp: () -> Boolean,
    private val onLeaseChanged: () -> Unit,
) {
    companion object {
        const val TTL_S = 0
        const val HR_MIN = 0
        const val HR_MAX = 0
        const val CONNECTED_MS = 0L
    }

    fun handle(method: String, extras: Map<String, Any?>, callerApps: Set<String>): Map<String, Any?> =
        mapOf("ok" to false, "reason" to "payload")

    fun isActive(): Boolean = false
    fun putSample(hr: Int, contact: Boolean, batteryPct: Int?): Boolean = false
    fun setLink(strap: String) {}
    fun release() {}
}
