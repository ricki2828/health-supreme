package wtf.openstrap.openstrap_edge

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Typeface
import android.graphics.drawable.BitmapDrawable
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.abs

/** The fitness widget, drawn by Android itself on a Pixel 8 Pro sized screen. Every figure is invented. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], application = Application::class, qualifiers = "w448dp-h997dp-xxhdpi")
class DeckWidgetTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private val made: Instant = Instant.parse("2030-01-05T10:20:00Z")
    private val context: Context get() = RuntimeEnvironment.getApplication()

    private fun tile(key: String, title: String, app: String, big: String, colour: String, asOf: String?, words: String,
                     withDay: Boolean = false, dayOnly: Boolean = false, line: String = "[]", trend: String = "") =
        """{"key":"$key","title":"$title","app":"$app","big":"$big","colour":"$colour","as_of":${asOf?.let { "\"$it\"" }},"words":"$words","with_day":$withDay,"day_only":$dayOnly,"line":$line$trend}"""

    private val wave = (0..40).joinToString(",", "[[", "],[[0.8,0.2],[0.9,0.7],[1.0,0.5]]]") { "[${it / 60.0},${0.5 + 0.4 * kotlin.math.sin(it / 2.0)}]" }

    private fun trend(period: String, change: String, dir: String) =
        ""","period":"$period","change":"$change","dir":"$dir","usual":[[[0.0,0.45],[1.0,0.55]]]"""

    private fun reply(vararg swap: Pair<String, String>): String {
        val day = "2030-01-05"
        val tiles = linkedMapOf(
            "recovery" to tile("recovery", "Recovery", "health", "81%", "green", day, "today", dayOnly = true, line = wave, trend = trend("30d", "13 pts", "up")),
            "strain" to tile("strain", "Strain", "health", "12.3", "amber", day, "target 14-17", dayOnly = true, line = wave, trend = trend("30d", "steady", "")),
            "sleep_min" to tile("sleep_min", "Avg sleep", "health", "10h48", "red", day, "7 nights", line = wave, trend = trend("30d", "108 min", "down")),
            "fitness_age" to tile("fitness_age", "Fitness age", "health", "38.8", "green", day, "today", dayOnly = true),
            "vo2" to tile("vo2", "VO2 max", "health", "48.8", "red", "2029-12-28", "", withDay = true),
            "weight_kg" to tile("weight_kg", "Weight", "health", "108.8", "amber", day, "kg, average"),
            "body_fat_pct" to tile("body_fat_pct", "Body fat", "health", "28.8%", "red", "2030-01-02", "", withDay = true),
            "run_5k_s" to tile("run_5k_s", "5 km best", "run", "28:48", "amber", "2029-12-28", "", withDay = true, line = wave, trend = trend("90d", "108s slower", "down")),
            "run_8k_s" to tile("run_8k_s", "8 km best", "run", "48:48", "red", "2030-01-02", "", withDay = true, line = "[[[0.0,0.0]],[[0.8,0.9],[1.0,1.0]]]"),
            "x4_pace_s" to tile("x4_pace_s", "4x4 pace", "run", "?", "dark", null, "none in 30 days"),
            "chin_ups" to tile("chin_ups", "Chin-ups", "gym", "18", "green", "2029-12-28", "best, ", withDay = true),
        )
        swap.forEach { (k, v) -> tiles[k] = v }
        return """{"v":1,"day":"$day","made_at":${made.epochSecond},"tiles":[${tiles.values.joinToString(",")}]}"""
    }

    private fun read(json: String?, now: Instant = made) =
        DeckTiles.read(json, now, zone) { DateTimeFormatter.ofPattern("HH:mm").format(it.atZone(zone)) }

    @Test fun wordsFollowThePhonesDay() {
        val same = read(reply())!!
        assertEquals("Updated 18:20", same.updated)
        assertEquals("today" to "green", same.tiles["recovery"]!!.run { small to colour })
        assertEquals("28 Dec 2029", same.tiles["vo2"]!!.small)
        assertEquals("best, 28 Dec 2029", same.tiles["chin_ups"]!!.small)
        assertEquals("none in 30 days", same.tiles["x4_pace_s"]!!.small)
        assertEquals(false, same.old)

        // Five past midnight: yesterday's recovery is not today's, the averages stand.
        val next = read(reply(), Instant.parse("2030-01-05T16:05:00Z"))!!
        assertEquals("Updated 5 Jan, 18:20", next.updated)
        for (k in listOf("recovery", "strain", "fitness_age")) assertEquals(k, "5 Jan" to "dark", next.tiles[k]!!.run { small to colour })
        assertEquals("kg, average" to "amber", next.tiles["weight_kg"]!!.run { small to colour })
        assertEquals(false, next.old)
        assertEquals(true, read(reply(), made.plusSeconds(26L * 3600 + 1))!!.old)
    }

    @Test fun theTrendIsReadAndSpoken() {
        val b = read(reply())!!
        assertEquals(listOf("30d", "13 pts", "up"), b.tiles["recovery"]!!.run { listOf(period, change, dir) })
        assertEquals(1, b.tiles["recovery"]!!.usual.size)
        assertEquals("Recovery 81%, today, in 30 days up 13 pts", b.tiles["recovery"]!!.spoken)
        assertEquals("Strain 12.3, target 14-17, in 30 days steady", b.tiles["strain"]!!.spoken)
        assertEquals("5 km best 28:48, 28 Dec 2029, in 90 days 108s slower", b.tiles["run_5k_s"]!!.spoken)
        // An older server sends the line alone.
        assertEquals("" to 0, b.tiles["run_8k_s"]!!.run { period to usual.size })
        assertEquals("8 km best 48:48, 2 Jan", b.tiles["run_8k_s"]!!.spoken)
    }

    /** Every tile with a label still shows its line at both sizes people use: something is drawn under the label, in the lowest 24 dp. */
    @Test fun theLabelLeavesRoomForTheLine() {
        val blank = read(reply())!!.let { b -> b.copy(tiles = b.tiles.mapValues { it.value.copy(line = emptyList()) }) }
        for (h in listOf(510, 640)) {
            fun low(board: DeckBoard, name: String, i: Int): Int {
                val bm = (draw(name, board, 416, h).findViewById<ImageView>(DeckLayout.VIEWS[i]).drawable as BitmapDrawable).bitmap
                val ink = bm.getPixel(bm.width / 2, bm.height - 6)
                return (bm.height - 72 until bm.height - 24).sumOf { y -> (30 until bm.width - 30).count { bm.getPixel(it, y) != ink } }
            }
            for (i in listOf(0, 1, 2, 8)) {
                assertTrue("tile $i at $h", low(read(reply())!!, "room-$h", i) > 200)
                assertEquals("no line, tile $i at $h", 0, low(blank, "blank-$h", i))
            }
        }
    }

    @Test fun unreadableRepliesDrawNothing() {
        for (bad in listOf(null, "", "{", "[]", "{}", reply().replace("\"v\":1", "\"v\":2"), reply().replace("2030-01-05", "soon"))) assertNull(bad, read(bad))
        assertEquals("dark", read(reply("strain" to tile("strain", "Strain", "health", "9", "pink", null, "x")))!!.tiles["strain"]!!.colour)
    }

    private val painter by lazy {
        val f = File("../../assets/fonts")
        DeckPainter(Typeface.createFromFile(File(f, "BarlowCondensed/BarlowCondensed-ExtraBold.ttf")) to Typeface.createFromFile(File(f, "Manrope/Manrope-700.ttf")))
    }

    /** Puts the widget in a home screen cell of [w] x [h] dp, checks its places and memory, and saves a picture. */
    private fun draw(name: String, board: DeckBoard?, w: Int, h: Int): View {
        val dm = context.resources.displayMetrics
        val d = dm.density
        val views = DeckWidgetProvider.views(context, board, w.toFloat(), h.toFloat(), painter)
        val parent = FrameLayout(context)
        val root = views.apply(context, parent)
        root.measure(View.MeasureSpec.makeMeasureSpec((w * d).toInt(), View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec((h * d).toInt(), View.MeasureSpec.EXACTLY))
        root.layout(0, 0, root.measuredWidth, root.measuredHeight)
        var bytes = 0L
        DeckLayout.sizes(w.toFloat(), h.toFloat()).forEachIndexed { i, (key, tw, th) ->
            val v = root.findViewById<ImageView>(DeckLayout.VIEWS[i])
            if (board == null || v.visibility != View.VISIBLE) return@forEachIndexed
            assertTrue("$name $key width ${v.width / d} vs $tw", abs(v.width / d - tw) < 1.5f)
            assertTrue("$name $key height ${v.height / d} vs $th", abs(v.height / d - th) < 1.5f)
            assertTrue("$name $key is tapped", v.hasOnClickListeners())
            assertTrue("$name $key is spoken", !v.contentDescription.isNullOrBlank())
            bytes += (v.drawable as BitmapDrawable).bitmap.let { it.rowBytes.toLong() * it.height }
        }
        // AppWidgetServiceImpl: 6 * width * height of the screen in pixels
        val limit = 6L * dm.widthPixels * dm.heightPixels
        assertTrue("$name takes $bytes of $limit", bytes < limit * 3 / 4)
        val pic = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
        Canvas(pic).apply { drawColor(0xFF24364A.toInt()) }.let(root::draw)
        val out = File("../../build/app/deck-widget").apply { mkdirs() }
        File(out, "$name.png").outputStream().use { pic.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return root
    }

    @Test fun fiveByFive() { draw("5x5", read(reply()), 416, 640) }
    @Test fun fiveByFour() { draw("5x4", read(reply()), 416, 510) }
    @Test fun smallest() { draw("smallest", read(reply()), 250, 300) }
    @Test fun wholeScreen() { draw("whole-screen", read(reply()), 448, 900) }
    @Test fun nextDay() { draw("next-day", read(reply(), made.plusSeconds(30L * 3600)), 416, 640) }

    @Test fun beforeTheFirstReplyOnlyTheNoteShows() {
        val root = draw("empty", null, 416, 640)
        assertEquals(View.GONE, root.findViewById<View>(R.id.deck_rows).visibility)
        val note = root.findViewById<ImageView>(R.id.deck_note)
        assertEquals(View.VISIBLE, note.visibility)
        assertTrue(note.hasOnClickListeners() && note.contentDescription == "Open Health Supreme to fill this widget")
        assertEquals(View.VISIBLE, draw("5x5", read(reply()), 416, 640).findViewById<View>(R.id.deck_rows).visibility)
    }

    /** Written by the server's own code (companion-server tests/test_deck_tiles.py) at 07:00 in Singapore, the day before in UTC. */
    @Test fun theServersOwnSampleFillsTheBoard() {
        val now = Instant.parse("2030-01-04T23:00:00Z")
        val board = read(File("../../test/hs/fixtures/deck_tiles_reply.json").readText(), now)!!
        assertEquals(DeckLayout.ROWS.flatMap { it.keys }.toSet() - DeckLayout.INFO, board.tiles.keys)
        assertEquals("fastest first", listOf("x4_pace_s", "run_5k_s", "run_8k_s"), DeckLayout.ROWS[2].keys)
        assertEquals("Updated 07:00", board.updated)
        assertEquals("today" to "green", board.tiles["recovery"]!!.run { small to colour })
        assertEquals("target 14-17" to "amber", board.tiles["strain"]!!.run { small to colour })
        assertEquals("best, 28 Dec 2029", board.tiles["chin_ups"]!!.small)
        assertTrue(board.tiles["run_5k_s"]!!.line.isNotEmpty())
        assertEquals("28d" to "12s faster", board.tiles["run_5k_s"]!!.run { period to change })
        draw("server-sample", board, 416, 640)
    }

    private fun install(pkg: String) {
        val pm = shadowOf(context.packageManager)
        val main = ComponentName(pkg, "$pkg.Main")
        pm.addActivityIfNotPresent(main)
        pm.addIntentFilterForActivity(main, IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) })
    }

    @Test fun eachTileOpensItsOwnApp() {
        install("app.runsolo.dogfood")
        install("app.gymsupreme")
        assertEquals("app.runsolo.dogfood", DeckWidgetProvider.intentFor(context, "run").component!!.packageName)
        assertEquals("app.gymsupreme", DeckWidgetProvider.intentFor(context, "gym").component!!.packageName)
        install("app.runsupreme")       // the Play app comes first
        assertEquals("app.runsupreme", DeckWidgetProvider.intentFor(context, "run").component!!.packageName)

        // The taps as the widget holds them: three apps, none overwritten by another.
        val root = draw("5x5", read(reply()), 416, 640)
        fun tap(i: Int): String {
            root.findViewById<View>(DeckLayout.VIEWS[i]).performClick()
            return shadowOf(context as Application).nextStartedActivity.component!!.packageName
        }
        assertEquals(listOf(context.packageName, "app.runsupreme", "app.gymsupreme", context.packageName), listOf(0, 7, 10, 11).map(::tap))
    }

    @Test fun withoutTheAppATapOpensHealth() {
        val none = DeckWidgetProvider.intentFor(context, "run")
        assertNotNull(none.component)
        assertEquals(context.packageName, none.component!!.packageName)     // Run is not installed: this app
    }
}
