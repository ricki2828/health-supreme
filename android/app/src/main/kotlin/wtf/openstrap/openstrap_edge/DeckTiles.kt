package wtf.openstrap.openstrap_edge

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale

/** One tile as it is drawn: every word already chosen for the phone's own day. */
internal data class DeckTile(
    val key: String,
    val title: String,
    val app: String,
    val big: String,
    val small: String,
    val colour: String,
    /** Trend pieces, each a list of x, y in 0..1 (y 1 = top). A gap between two pieces is days without readings. */
    val line: List<List<Pair<Float, Float>>>,
    /** The 90-day average on the same scale, drawn faint behind [line]. */
    val usual: List<List<Pair<Float, Float>>> = emptyList(),
    /** The words over the line ("30d", "3 pts") and its arrow, "up", "down" or none. Empty from an older server. */
    val period: String = "",
    val change: String = "",
    val dir: String = "",
) {
    /** The tile as it is read aloud. */
    val spoken: String get() = "$title $big, $small" + if (period.isEmpty()) "" else ", in ${period.removeSuffix("d")} days ${if (dir.isEmpty() || change.endsWith("er")) "" else "$dir "}$change"
}

internal data class DeckBoard(val tiles: Map<String, DeckTile>, val updated: String, val old: Boolean)

/**
 * The server's reply (`GET /v1/overlay/tiles`, saved by `WidgetService.setDeckTiles`) to what the widget says NOW.
 * The reply can be days old when it is drawn: a figure that belongs to one day (recovery, strain, fitness age) says
 * "today" only on that day, and afterwards shows its date on a grey tile. Null for anything unreadable.
 */
internal object DeckTiles {
    private const val OLD_AFTER_S = 26L * 3600
    private val COLOURS = setOf("green", "amber", "red", "dark")

    fun read(json: String?, now: Instant, zone: ZoneId, time: (Instant) -> String): DeckBoard? {
        if (json.isNullOrEmpty()) return null
        return try {
            val j = JSONObject(json)
            if (j.getInt("v") != 1) return null
            val today = now.atZone(zone).toLocalDate()
            val list = j.getJSONArray("tiles")
            val tiles = (0 until list.length()).map { tile(list.getJSONObject(it), today) }.associateBy { it.key }
            val made = Instant.ofEpochSecond(j.getLong("made_at"))
            val madeDay = made.atZone(zone).toLocalDate()
            val at = time(made)
            DeckBoard(
                tiles,
                if (madeDay == today) "Updated $at" else "Updated ${day(madeDay, today)}, $at",
                now.epochSecond - made.epochSecond > OLD_AFTER_S,
            )
        } catch (_: JSONException) {
            null
        } catch (_: DateTimeParseException) {
            null
        }
    }

    private fun tile(t: JSONObject, today: LocalDate): DeckTile {
        val asOf = if (t.isNull("as_of")) null else LocalDate.parse(t.getString("as_of"))
        val past = t.getBoolean("day_only") && asOf != today
        val words = t.getString("words")
        val small = when {
            past -> asOf?.let { day(it, today) } ?: ""
            t.getBoolean("with_day") && asOf != null -> words + day(asOf, today)
            else -> words
        }
        val colour = t.getString("colour")
        return DeckTile(
            t.getString("key"), t.getString("title"), t.getString("app"), t.getString("big"), small,
            if (past || colour !in COLOURS) "dark" else colour,
            pieces(t.getJSONArray("line")), t.optJSONArray("usual")?.let(::pieces).orEmpty(),
            t.optString("period"), t.optString("change"), t.optString("dir"),
        )
    }

    private fun pieces(a: JSONArray): List<List<Pair<Float, Float>>> = (0 until a.length()).map { p ->
        val piece = a.getJSONArray(p)
        (0 until piece.length()).map { i ->
            val xy = piece.getJSONArray(i)
            xy.getDouble(0).toFloat().coerceIn(0f, 1f) to xy.getDouble(1).toFloat().coerceIn(0f, 1f)
        }
    }

    private fun day(d: LocalDate, today: LocalDate): String =
        d.format(DateTimeFormatter.ofPattern(if (d.year == today.year) "d MMM" else "d MMM yyyy", Locale.ENGLISH))
}
