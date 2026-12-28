package wtf.openstrap.openstrap_edge

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Bundle
import android.text.format.DateFormat
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import java.time.Instant
import java.time.ZoneId
import java.util.Date
import kotlin.math.min
import kotlin.math.sqrt

/** Where each tile sits. The same weights and margin as res/layout/widget_deck.xml. */
internal object DeckLayout {
    const val INFO = "info"
    const val MARGIN = 4f

    class Row(val weight: Float, val keys: List<String>)

    val ROWS = listOf(
        Row(172f, listOf("recovery", "strain", "sleep_min")),
        Row(122f, listOf("fitness_age", "vo2", "weight_kg", "body_fat_pct")),
        Row(156f, listOf("run_5k_s", "run_8k_s", "x4_pace_s")),
        Row(120f, listOf("chin_ups", INFO)),
    )
    val VIEWS = intArrayOf(
        R.id.deck_0, R.id.deck_1, R.id.deck_2, R.id.deck_3, R.id.deck_4, R.id.deck_5,
        R.id.deck_6, R.id.deck_7, R.id.deck_8, R.id.deck_9, R.id.deck_10, R.id.deck_11,
    )

    /** key, width dp, height dp in the order of [VIEWS]. */
    fun sizes(w: Float, h: Float): List<Triple<String, Float, Float>> {
        val rows = ROWS.sumOf { it.weight.toDouble() }.toFloat()
        return ROWS.flatMap { row ->
            val parts = row.keys.sumOf { if (it == INFO) 2 else 1 }
            val free = w - 2 * MARGIN * row.keys.size       // Android takes the margins off first, then shares by weight
            row.keys.map { k ->
                val part = if (k == INFO) 2 else 1
                Triple(k, free * part / parts, h * row.weight / rows - 2 * MARGIN)
            }
        }
    }
}

/**
 * Fitness widget: the desk deck's figures of Health, Run and Gym on one board. Draws the reply saved by
 * `WidgetService.setDeckTiles`; no network here. A tap on a tile opens the app its figure comes from.
 */
class DeckWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        for (id in appWidgetIds) render(context, appWidgetManager, id, widgetData)
    }

    override fun onAppWidgetOptionsChanged(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle) {
        render(context, appWidgetManager, appWidgetId, HomeWidgetPlugin.getData(context))
    }

    private fun render(context: Context, manager: AppWidgetManager, id: Int, prefs: SharedPreferences) {
        val o = manager.getAppWidgetOptions(id)
        // Upright, a launcher gives the smaller width and the larger height.
        val w = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH).takeIf { it > 0 } ?: 400
        val h = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT).takeIf { it > 0 } ?: 600
        val board = DeckTiles.read(prefs.getString(KEY, null), Instant.now(), ZoneId.systemDefault()) {
            DateFormat.getTimeFormat(context).format(Date.from(it))
        }
        manager.updateAppWidget(id, views(context, board, w.toFloat(), h.toFloat(), DeckPainter(fonts(context))))
    }

    private fun fonts(context: Context): Pair<Typeface, Typeface> = try {
        Typeface.createFromAsset(context.assets, "flutter_assets/assets/fonts/BarlowCondensed/BarlowCondensed-ExtraBold.ttf") to
            Typeface.createFromAsset(context.assets, "flutter_assets/assets/fonts/Manrope/Manrope-700.ttf")
    } catch (_: RuntimeException) {
        Typeface.DEFAULT_BOLD to Typeface.DEFAULT_BOLD
    }

    companion object {
        const val KEY = "deck_tiles"

        /** Height of deck_note in res/layout/widget_deck.xml. */
        private const val NOTE_H = 72f
        private val APPS = mapOf(
            "run" to listOf("app.runsupreme", "app.runsolo.dogfood"),
            "gym" to listOf("app.gymsupreme", "app.gymsupreme.dogfood"),
        )

        /**
         * Android refuses a widget whose pictures take more than 1.5 screens of memory. Sharp up to the screen's own
         * density, and never more than about one screen in all.
         */
        internal fun scale(w: Float, h: Float, density: Float, screenPx: Long): Float =
            min(density, sqrt(screenPx / (w * h).coerceAtLeast(1f)))

        internal fun views(context: Context, board: DeckBoard?, w: Float, h: Float, painter: DeckPainter): RemoteViews {
            val dm = context.resources.displayMetrics
            val s = scale(w, h, dm.density, dm.widthPixels.toLong() * dm.heightPixels)
            val out = RemoteViews(context.packageName, R.layout.widget_deck)
            // Before the first reply the note stands alone in the top row, not in a corner.
            out.setViewVisibility(R.id.deck_note, if (board == null) View.VISIBLE else View.GONE)
            out.setViewVisibility(R.id.deck_rows, if (board == null) View.GONE else View.VISIBLE)
            if (board == null) {
                val nw = w - 2 * DeckLayout.MARGIN
                val pic = Bitmap.createBitmap((nw * s).toInt().coerceAtLeast(1), (NOTE_H * s).toInt(), Bitmap.Config.ARGB_8888)
                painter.info(Canvas(pic).apply { scale(s, s) }, nw, NOTE_H, null)
                out.setImageViewBitmap(R.id.deck_note, pic)
                out.setContentDescription(R.id.deck_note, painter.infoWords(null))
                out.setOnClickPendingIntent(R.id.deck_note, open(context, "health"))
                return out
            }
            DeckLayout.sizes(w, h).forEachIndexed { i, (key, tw, th) ->
                val view = DeckLayout.VIEWS[i]
                val tile = board.tiles[key]
                if (key != DeckLayout.INFO && tile == null) {
                    out.setViewVisibility(view, View.INVISIBLE)
                    return@forEachIndexed
                }
                out.setViewVisibility(view, View.VISIBLE)
                val pic = Bitmap.createBitmap((tw * s).toInt().coerceAtLeast(1), (th * s).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
                val c = Canvas(pic).apply { scale(s, s) }
                if (tile == null) painter.info(c, tw, th, board) else painter.tile(c, tw, th, tile)
                out.setImageViewBitmap(view, pic)
                out.setContentDescription(view, if (tile == null) painter.infoWords(board) else "${tile.title} ${tile.big}, ${tile.small}")
                out.setOnClickPendingIntent(view, open(context, tile?.app ?: "health"))
            }
            return out
        }

        internal fun intentFor(context: Context, app: String): Intent =
            APPS[app].orEmpty().firstNotNullOfOrNull { context.packageManager.getLaunchIntentForPackage(it) }
                ?: Intent(context, MainActivity::class.java)

        private fun open(context: Context, app: String): PendingIntent = PendingIntent.getActivity(
            context,
            when (app) { "run" -> 7101; "gym" -> 7102; else -> 7100 },
            intentFor(context, app),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}

/** Draws one tile, in dp. Words that are too wide get smaller, never cut. */
internal class DeckPainter(fonts: Pair<Typeface, Typeface>) {
    private val figure = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = fonts.first }
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = fonts.second }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2.6f
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }

    /** Draws [s] with its top at [y]; returns the bottom. */
    private fun put(c: Canvas, p: Paint, s: String, x: Float, y: Float, size: Float, max: Float, colour: Int, line: Float): Float {
        p.color = colour
        p.textSize = size
        val w = p.measureText(s)
        if (w > max) p.textSize = size * max / w
        c.drawText(s, x, y + size * line, p)
        return y + size * line
    }

    private fun card(c: Canvas, w: Float, h: Float, colour: Int) {
        fill.color = colour
        c.drawRoundRect(RectF(0f, 0f, w, h), 18f, 18f, fill)
    }

    fun tile(c: Canvas, w: Float, h: Float, t: DeckTile) {
        val dark = t.colour == "dark"
        card(c, w, h, when (t.colour) { "green" -> GREEN; "amber" -> AMBER; "red" -> RED; else -> DARK })
        val ink = if (dark) WHITE else INK
        val pad = min(12f, w * 0.1f)
        val room = w - 2 * pad
        val k = min(1f, h / 104f)       // a low tile gets smaller words
        var y = put(c, text, t.title, pad, 8f * k, 14.5f * k, room, ink, 1f)
        val big = min(min(54f, w * 0.4f), h * 0.42f)
        y = put(c, figure, t.big, pad, y + 5f * k, big, room, ink, 0.8f)
        y = put(c, text, t.small, pad, y + 5f * k, 13f * k, room, ink, 1f)
        val top = y + 11f
        if (h - 10f - top < 16f || t.line.isEmpty()) return
        line(c, t.line, pad + 1f, top, w - pad - 4f, h - 11f, if (dark) WHITE else LINE)
    }

    private fun line(c: Canvas, pieces: List<List<Pair<Float, Float>>>, l: Float, t: Float, r: Float, b: Float, colour: Int) {
        stroke.color = colour
        fill.color = colour
        fun x(p: Pair<Float, Float>) = l + p.first * (r - l)
        fun y(p: Pair<Float, Float>) = b - p.second * (b - t)
        for (piece in pieces) {
            if (piece.size == 1) c.drawCircle(x(piece[0]), y(piece[0]), 2f, fill)
            val path = Path()
            piece.forEachIndexed { i, p -> if (i == 0) path.moveTo(x(p), y(p)) else path.lineTo(x(p), y(p)) }
            c.drawPath(path, stroke)
        }
        pieces.lastOrNull()?.lastOrNull()?.let { c.drawCircle(x(it), y(it), 3.6f, fill) }
    }

    fun infoWords(board: DeckBoard?): String = board?.updated ?: "Open Health Supreme to fill this widget"

    fun info(c: Canvas, w: Float, h: Float, board: DeckBoard?) {
        card(c, w, h, DARK)
        val room = w - 24f
        val k = min(1f, h / 90f)
        if (board == null) {
            val y = put(c, text, "No figures yet", 12f, 10f * k, 14.5f * k, room, WHITE, 1f)
            put(c, text, "Open Health Supreme and link your server", 12f, y + 7f * k, 13f * k, room, GREY, 1f)
            return
        }
        var y = put(c, text, board.updated, 12f, 10f * k, 14.5f * k, room, if (board.old) AMBER else WHITE, 1f)
        y = put(c, text, if (board.old) "Open Health Supreme to update" else "Tap a tile to open its app", 12f, y + 6f * k, 13f * k, room, GREY, 1f)
        var x = 12f
        text.textSize = 13f * k
        for ((colour, word) in listOf(GREEN to "good", AMBER to "close", RED to "work on it")) {
            fill.color = colour
            c.drawRoundRect(RectF(x, y + 14f * k, x + 12f, y + 14f * k + 12f), 4f, 4f, fill)
            text.color = WHITE
            c.drawText(word, x + 17f, y + 25f * k, text)
            x += 17f + text.measureText(word) + 12f
        }
    }

    private companion object {
        const val GREEN = 0xFF2FBF6E.toInt()
        const val AMBER = 0xFFF2AE2B.toInt()
        const val RED = 0xFFF2504A.toInt()
        const val DARK = 0xE60D1117.toInt()
        const val INK = 0xFF0B0D10.toInt()
        const val LINE = 0xC00B0D10.toInt()
        const val WHITE = 0xFFFFFFFF.toInt()
        const val GREY = 0xFFA9B4C2.toInt()
    }
}
