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
 * one lock (provider and channel handler share the process).
 */
class SiblingQueue(
    private val file: File,
    private val max: Int = 256,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    data class Entry(val seq: Long, val json: String)

    private val lock = Any()

    fun append(json: String): Long = synchronized(lock) {
        val all = read()
        val seq = maxOf((all.lastOrNull()?.seq ?: 0L) + 1, clock())
        write((all + Entry(seq, json)).takeLast(max))
        seq
    }

    fun peek(): List<Entry> = synchronized(lock) { read() }

    /** Removes every entry up to and including [throughSeq]. */
    fun ack(throughSeq: Long) = synchronized(lock) {
        write(read().filter { it.seq > throughSeq })
    }

    private fun read(): List<Entry> {
        if (!file.exists()) return emptyList()
        return try {
            file.readLines().mapNotNull { line ->
                val tab = line.indexOf('\t')
                val seq = if (tab > 0) line.substring(0, tab).toLongOrNull() else null
                if (seq == null) null else Entry(seq, line.substring(tab + 1))
            }
        } catch (e: java.io.IOException) {
            emptyList()
        }
    }

    private fun write(entries: List<Entry>) {
        val tmp = File(file.parentFile, file.name + ".tmp")
        FileOutputStream(tmp).use { out ->
            out.write(entries.joinToString("") { "${it.seq}\t${it.json}\n" }.toByteArray())
            out.fd.sync()
        }
        if (!tmp.renameTo(file)) {
            file.delete()
            if (!tmp.renameTo(file)) throw java.io.IOException("queue rename failed")
        }
    }
}
