package wtf.openstrap.openstrap_edge

import java.io.File
import java.io.FileOutputStream

/**
 * Signals that SiblingProvider accepted and Dart has not yet written to its
 * database. The provider cannot touch Dart's sqflite file safely, so it appends
 * here; Dart reads with [peek], writes, and only then [ack]s, so a crash between
 * the two replays rather than loses (Dart's write is idempotent).
 *
 * One line per entry, `<seq>\t<json>`. Bounded: the oldest are dropped past
 * [max]. Every change rewrites a temp file and renames it over the queue, under
 * one process-wide lock (provider and channel handler share the process).
 */
class SiblingQueue(
    private val file: File,
    private val max: Int = 256,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    data class Entry(val seq: Long, val json: String)

    fun append(json: String): Long = synchronized(LOCK) {
        val all = read()
        // Never backwards, even across an empty queue or a clock set back: a
        // stale ack(seq) from Dart must not be able to delete a newer entry.
        val seq = maxOf((all.lastOrNull()?.seq ?: 0L) + 1, clock(), lastSeq + 1)
        lastSeq = seq
        write((all + Entry(seq, json)).takeLast(max))
        seq
    }

    fun peek(): List<Entry> = synchronized(LOCK) { read() }

    /** Empties the queue (a data reset). */
    fun clear() = synchronized(LOCK) { write(emptyList()) }

    /** Removes every entry up to and including [throughSeq]. */
    fun ack(throughSeq: Long) = synchronized(LOCK) {
        write(read().filter { it.seq > throughSeq })
    }

    private fun read(): List<Entry> {
        if (!file.exists()) return emptyList()
        // Only a missing file is an empty queue. A read error propagates, so an
        // append or ack never writes over entries it could not read.
        return file.readLines().mapNotNull { line ->
            val tab = line.indexOf('\t')
            val seq = if (tab > 0) line.substring(0, tab).toLongOrNull() else null
            if (seq == null) null else Entry(seq, line.substring(tab + 1))
        }
    }

    private fun write(entries: List<Entry>) {
        val tmp = File(file.parentFile, file.name + "." + java.util.UUID.randomUUID() + ".tmp")
        try {
            FileOutputStream(tmp).use { out ->
                out.write(entries.joinToString("") { "${it.seq}\t${it.json}\n" }.toByteArray())
                out.fd.sync()
            }
            // rename(2) replaces the target atomically; never delete the live queue.
            if (!tmp.renameTo(file)) throw java.io.IOException("queue rename failed")
        } catch (t: Throwable) {
            tmp.delete()
            throw t
        }
    }

    companion object {
        /** Process-wide: [SiblingBridge] builds a queue per call, and the provider
         *  (binder threads) and the channel handler share the one file. */
        private val LOCK = Any()
        @Volatile private var lastSeq = 0L
    }
}
