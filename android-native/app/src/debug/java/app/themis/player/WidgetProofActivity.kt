package app.themis.player

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.os.Bundle
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * Debug-only widget proof host: applies the real RemoteViews exactly
 * as a launcher would (RemoteViews.apply) at medium (4x2) and small
 * (2x2) sizes so CI can screenshot them without binding a widget
 * (BIND_APPWIDGET is signature-only). Not in release builds.
 *
 * Extra "seed"=true (default) writes a proof snapshot first;
 * seed=false renders whatever the service last published.
 */
class WidgetProofActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.getBooleanExtra("seed", true)) {
            NowPlayingWidget.publishSnapshot(
                this,
                title = "Midnight City Lights",
                artist = "THEMIS Proof Ensemble",
                isPlaying = true,
                cover = proofCover(),
            )
        }
        val density = resources.displayMetrics.density
        fun dp(v: Int) = (v * density).toInt()

        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(0x1A, 0x1A, 0x1E))
            setPadding(dp(16), dp(24), dp(16), dp(24))
            gravity = Gravity.CENTER_HORIZONTAL
        }
        fun label(text: String) = TextView(this).apply {
            this.text = text
            setTextColor(Color.WHITE)
            textSize = 13f
            setPadding(0, dp(14), 0, dp(8))
        }
        column.addView(label("THEMIS widget — medium 4x2"))
        column.addView(
            NowPlayingWidget.buildViews(this, small = false).apply(this, column),
            LinearLayout.LayoutParams(dp(340), dp(120)),
        )
        column.addView(label("THEMIS widget — small 2x2"))
        column.addView(
            NowPlayingWidget.buildViews(this, small = true).apply(this, column),
            LinearLayout.LayoutParams(dp(170), dp(170)),
        )
        setContentView(ScrollView(this).apply { addView(column) })
    }

    private fun proofCover(): Bitmap {
        val s = 480
        val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = LinearGradient(
            0f, 0f, s.toFloat(), s.toFloat(),
            Color.rgb(0x3A, 0x3A, 0x42), Color.BLACK, Shader.TileMode.CLAMP,
        )
        canvas.drawRect(0f, 0f, s.toFloat(), s.toFloat(), paint)
        paint.shader = null
        paint.color = Color.WHITE
        val heights = intArrayOf(90, 200, 300, 200, 90)
        for ((i, h) in heights.withIndex()) {
            val x = s / 2f - 144f + i * 72f
            canvas.drawRoundRect(x - 18f, s / 2f - h / 2f, x + 18f, s / 2f + h / 2f, 18f, 18f, paint)
        }
        return bmp
    }
}
