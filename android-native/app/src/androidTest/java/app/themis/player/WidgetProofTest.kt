package app.themis.player

import android.app.Instrumentation
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit

/**
 * Widget proof, run in CI on the emulator:
 *  1. Render: WidgetProofActivity applies the real RemoteViews
 *     (medium + small) like a launcher; assert title/artist/status
 *     text landed and screenshot both sizes.
 *  2. Controls: load a 2-track local queue into the real
 *     PlaybackService, then drive it with the exact broadcasts the
 *     widget buttons send (next / toggle / toggle / prev), asserting
 *     the player moved and the published widget snapshot followed.
 * Screenshots land in the app external files dir under proof/.
 */
@RunWith(AndroidJUnit4::class)
class WidgetProofTest {

    private val instrumentation: Instrumentation
        get() = InstrumentationRegistry.getInstrumentation()
    private val ctx: Context get() = instrumentation.targetContext
    private val device: UiDevice get() = UiDevice.getInstance(instrumentation)

    private fun shot(name: String) {
        val dir = File(ctx.getExternalFilesDir(null), "proof").apply { mkdirs() }
        device.takeScreenshot(File(dir, "$name.png"))
        println("PROOF_WIDGET_SHOT $name")
    }

    private fun waitFor(desc: String, timeoutMs: Long = 15_000, cond: () -> Boolean) {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (cond()) {
                println("PROOF_WIDGET_OK $desc")
                return
            }
            Thread.sleep(250)
        }
        throw AssertionError("PROOF_WIDGET_TIMEOUT $desc")
    }

    private fun textsIn(root: View, id: Int, out: MutableList<String> = mutableListOf()): List<String> {
        if (root.id == id && root is TextView) out += root.text.toString()
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) textsIn(root.getChildAt(i), id, out)
        }
        return out
    }

    private fun proofCover(): Bitmap {
        val bmp = Bitmap.createBitmap(480, 480, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        paint.shader = android.graphics.LinearGradient(
            0f, 0f, 480f, 480f,
            android.graphics.Color.rgb(0x3A, 0x3A, 0x42),
            android.graphics.Color.BLACK,
            android.graphics.Shader.TileMode.CLAMP,
        )
        canvas.drawRect(0f, 0f, 480f, 480f, paint)
        paint.shader = null
        paint.color = android.graphics.Color.WHITE
        val heights = intArrayOf(90, 200, 300, 200, 90)
        for ((i, h) in heights.withIndex()) {
            val x = 240f - 144f + i * 72f
            canvas.drawRoundRect(x - 18f, 240f - h / 2f, x + 18f, 240f + h / 2f, 18f, 18f, paint)
        }
        return bmp
    }

    /** Inflate the real RemoteViews (as a launcher does) and draw
     *  them to a PNG. No activity launch: on the TCG emulator the
     *  main thread may not idle inside startActivitySync's window. */
    private fun renderWidget(small: Boolean, widthDp: Int, heightDp: Int, name: String): View {
        val density = ctx.resources.displayMetrics.density
        val w = (widthDp * density).toInt()
        val h = (heightDp * density).toInt()
        var root: View? = null
        instrumentation.runOnMainSync {
            val parent = FrameLayout(ctx)
            val view = NowPlayingWidget.buildViews(ctx, small).apply(ctx, parent)
            view.measure(
                View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY),
            )
            view.layout(0, 0, w, h)
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bmp))
            val dir = File(ctx.getExternalFilesDir(null), "proof").apply { mkdirs() }
            java.io.FileOutputStream(File(dir, "$name.png")).use {
                bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
            }
            root = view
        }
        println("PROOF_WIDGET_SHOT $name")
        return root!!
    }

    /** 30s of silence, 8kHz mono 16-bit WAV. */
    private fun silenceWav(name: String): File {
        val file = File(ctx.cacheDir, name)
        val sampleRate = 8000
        val dataSize = sampleRate * 30 * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray()); header.putInt(36 + dataSize)
        header.put("WAVE".toByteArray()); header.put("fmt ".toByteArray())
        header.putInt(16); header.putShort(1); header.putShort(1)
        header.putInt(sampleRate); header.putInt(sampleRate * 2)
        header.putShort(2); header.putShort(16)
        header.put("data".toByteArray()); header.putInt(dataSize)
        FileOutputStream(file).use {
            it.write(header.array())
            it.write(ByteArray(dataSize))
        }
        return file
    }

    private fun proofItem(file: File, title: String): MediaItem = MediaItem.Builder()
        .setMediaId(title)
        .setUri(Uri.fromFile(file))
        .setMediaMetadata(
            MediaMetadata.Builder()
                .setTitle(title)
                .setArtist("THEMIS Proof Ensemble")
                .build()
        )
        .build()

    private fun widgetPrefs() =
        ctx.getSharedPreferences("themis_widget", Context.MODE_PRIVATE)

    private fun <T> onMain(block: () -> T): T {
        var result: T? = null
        instrumentation.runOnMainSync { result = block() }
        @Suppress("UNCHECKED_CAST")
        return result as T
    }

    private fun sendWidgetAction(action: String) {
        ctx.sendBroadcast(Intent(ctx, NowPlayingWidget::class.java).setAction(action))
    }

    @Test
    fun widgetRenderAndControls() {
        // 1) Render proof, both sizes.
        NowPlayingWidget.publishSnapshot(
            ctx, "Midnight City Lights", "THEMIS Proof Ensemble",
            isPlaying = true, cover = proofCover(),
        )
        val medium = renderWidget(small = false, 340, 120, "widget-medium")
        val small = renderWidget(small = true, 170, 170, "widget-small")
        val titles = textsIn(medium, R.id.widget_title) + textsIn(small, R.id.widget_title)
        val artists = textsIn(medium, R.id.widget_artist) + textsIn(small, R.id.widget_artist)
        val statuses = textsIn(medium, R.id.widget_status)
        println("PROOF_WIDGET_TITLES $titles ARTISTS $artists STATUS $statuses")
        assertEquals(listOf("Midnight City Lights", "Midnight City Lights"), titles)
        assertEquals(listOf("THEMIS Proof Ensemble", "THEMIS Proof Ensemble"), artists)
        assertEquals(listOf("PLAYING"), statuses)

        // 2) Control proof against the real service + queue.
        val token = SessionToken(ctx, ComponentName(ctx, PlaybackService::class.java))
        val future = MediaController.Builder(ctx, token).buildAsync()
        val controller = future.get(15, TimeUnit.SECONDS)
        try {
            instrumentation.runOnMainSync {
                controller.setMediaItems(
                    listOf(
                        proofItem(silenceWav("proof1.wav"), "Proof Track One"),
                        proofItem(silenceWav("proof2.wav"), "Proof Track Two"),
                    ), 0, 0,
                )
                controller.prepare()
                controller.play()
            }
            waitFor("playing track one") {
                onMain { controller.isPlaying && controller.currentMediaItemIndex == 0 }
            }
            waitFor("snapshot track one") {
                widgetPrefs().getString("title", null) == "Proof Track One" &&
                    widgetPrefs().getBoolean("playing", false)
            }

            sendWidgetAction(NowPlayingWidget.ACTION_NEXT)
            waitFor("next -> index 1") { onMain { controller.currentMediaItemIndex } == 1 }
            waitFor("snapshot track two") {
                widgetPrefs().getString("title", null) == "Proof Track Two"
            }

            sendWidgetAction(NowPlayingWidget.ACTION_TOGGLE)
            waitFor("toggle -> paused") { !onMain { controller.isPlaying } }
            waitFor("snapshot paused") { !widgetPrefs().getBoolean("playing", true) }

            sendWidgetAction(NowPlayingWidget.ACTION_TOGGLE)
            waitFor("toggle -> playing") { onMain { controller.isPlaying } }

            instrumentation.runOnMainSync { controller.seekTo(0) }
            Thread.sleep(500)
            sendWidgetAction(NowPlayingWidget.ACTION_PREV)
            waitFor("prev -> index 0") { onMain { controller.currentMediaItemIndex } == 0 }

            // Render again from the live snapshot (no seed overwrite).
            renderWidget(small = false, 340, 120, "widget-after-controls")

            // Resume parity: seek into track one, pause (snapshot
            // saves queue+index+position), wipe the player queue as
            // process death would, then the widget toggle must
            // restore and PLAY the last track at ~the saved spot --
            // not open the app, not start from zero.
            instrumentation.runOnMainSync {
                controller.seekTo(10_000)
                controller.pause()
            }
            waitFor("snapshot position saved") {
                widgetPrefs().getLong("position_ms", 0L) >= 9_000L &&
                    widgetPrefs().getString("queue_json", null) != null
            }
            instrumentation.runOnMainSync { controller.clearMediaItems() }
            waitFor("queue wiped") {
                onMain { controller.mediaItemCount } == 0
            }
            sendWidgetAction(NowPlayingWidget.ACTION_TOGGLE)
            waitFor("widget resume plays last track") {
                onMain {
                    controller.isPlaying &&
                        controller.currentMediaItemIndex == 0 &&
                        controller.currentPosition >= 8_000L
                }
            }
            waitFor("snapshot resumed track one") {
                widgetPrefs().getString("title", null) == "Proof Track One" &&
                    widgetPrefs().getBoolean("playing", false)
            }
            renderWidget(small = false, 340, 120, "widget-resumed")
            println("PROOF_WIDGET_RESUME pos=" +
                onMain { controller.currentPosition })
            sendWidgetAction(NowPlayingWidget.ACTION_TOGGLE)
            waitFor("resume toggle pauses") { !onMain { controller.isPlaying } }
            println("PROOF_WIDGET_DONE")
        } finally {
            instrumentation.runOnMainSync {
                controller.pause()
                controller.clearMediaItems()
            }
            onMain { MediaController.releaseFuture(future) }
        }
    }
}
