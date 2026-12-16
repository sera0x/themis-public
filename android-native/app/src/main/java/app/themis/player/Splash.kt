package app.themis.player

import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sin

private val SplashEaseOut = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

// Gentler curve for the left-to-right sweep so the reveal tracks the
// timeline instead of rushing ahead of it (preview pacing).
private val SplashSweepEasing = CubicBezierEasing(0.45f, 0f, 0.25f, 1f)

private fun splashSweep(progress: Float, start: Float, end: Float): Float {
    val raw = ((progress - start) / (end - start)).coerceIn(0f, 1f)
    return SplashSweepEasing.transform(raw)
}

/** Eased 0..1 slice of the overall splash timeline. */
private fun splashPhase(progress: Float, start: Float, end: Float): Float {
    val raw = ((progress - start) / (end - start)).coerceIn(0f, 1f)
    return SplashEaseOut.transform(raw)
}

/**
 * Opening animation: a black overlay above the already-composing app,
 * so session checks and first loads run underneath and are never
 * blocked by it. ~1.2s, waveform mark only (no wordmark, matching
 * the a-wave-v2 preview): a thin sine thread draws left to right and
 * glowing waveform bars bloom in behind it into a diamond envelope,
 * settle, then the overlay fades out. Tap anywhere to skip. With the
 * system animator scale at 0 (reduced motion) the finished mark is
 * shown statically and simply fades. Nothing here touches playback,
 * so opening the app never autoplays.
 *
 * [proofProgress] / [proofReducedMotion] are emulator-proof hooks
 * (same pattern as force_social_hidden): they freeze one frame so CI
 * can screenshot start/mid/end deterministically. Normal launches
 * never set them.
 */
@Composable
fun OpeningSplashOverlay(
    proofProgress: Float? = null,
    proofReducedMotion: Boolean = false,
) {
    val ctx = LocalContext.current
    val reducedMotion = remember(proofReducedMotion) {
        proofReducedMotion || runCatching {
            Settings.Global.getFloat(
                ctx.contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) == 0f
        }.getOrDefault(false)
    }
    var visible by remember { mutableStateOf(true) }
    var skipping by remember { mutableStateOf(false) }
    val progress = remember {
        Animatable(proofProgress ?: if (reducedMotion) 1f else 0f)
    }
    val fade = remember { Animatable(1f) }
    val scope = rememberCoroutineScope()

    // Dismissal is wall-clock (Handler), never the animation clock:
    // with animator scale 0 the Animatable clock can stall and the
    // overlay would trap the app on the splash (proof runs hit this).
    LaunchedEffect(Unit) {
        if (proofProgress != null) return@LaunchedEffect
        val handler = Handler(Looper.getMainLooper())
        val dismiss = Runnable { visible = false }
        handler.postDelayed(dismiss, if (reducedMotion) 620L else 1250L)
        try {
            if (reducedMotion) {
                delay(380)
                fade.animateTo(0f, tween(240, easing = LinearEasing))
            } else {
                progress.animateTo(1f, tween(1200, easing = LinearEasing))
            }
            visible = false
        } finally {
            handler.removeCallbacks(dismiss)
        }
    }

    if (!visible) return

    val p = progress.value
    val endFade = if (reducedMotion || proofProgress != null) 1f
        else 1f - splashPhase(p, 0.88f, 1f)

    Box(
        Modifier
            .fillMaxSize()
            .alpha(fade.value * endFade)
            .background(Color.Black)
            .testTag("opening_splash")
            .semantics {
                contentDescription = "THEMIS opening animation. Tap to skip."
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
            ) {
                if (!skipping) {
                    skipping = true
                    scope.launch {
                        runCatching {
                            fade.animateTo(0f, tween(140, easing = LinearEasing))
                        }
                        visible = false
                    }
                    Handler(Looper.getMainLooper())
                        .postDelayed({ visible = false }, 300L)
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        SplashWaveformMark(p)
    }
}

/**
 * The waveform mark: 29 rounded bars in a diamond envelope with a
 * soft glow, revealed by a left-to-right sweep; a thin sine thread
 * runs ahead of the sweep and settles across the finished bars.
 */
@Composable
private fun SplashWaveformMark(progress: Float) {
    Canvas(Modifier.size(272.dp, 128.dp)) {
        val bars = 29
        val centerY = size.height / 2f
        val slot = size.width / bars
        val barWidth = 4.5.dp.toPx()
        val glowWidth = 10.dp.toPx()
        val maxHeight = size.height * 0.92f

        // Gentle settle: the whole mark eases from 98.5% to full size.
        val settle = 0.985f + 0.015f * splashPhase(progress, 0.55f, 0.9f)
        scale(settle, settle, pivot = Offset(size.width / 2f, centerY)) {
            val sweep = splashSweep(progress, 0.08f, 0.85f)

            for (i in 0 until bars) {
                // Diamond envelope with an alternating tall/short rhythm.
                val t = (i + 0.5f) / bars
                val envelope = sin(PI.toFloat() * t).pow(0.75f)
                val rhythm = if (i % 2 == 0) 1f else 0.74f
                val target = (maxHeight * envelope * rhythm)
                    .coerceAtLeast(12.dp.toPx())

                // Sweep reveal: bars bloom over a soft leading edge.
                val localRaw = ((sweep * (bars + 6) - i) / 6f).coerceIn(0f, 1f)
                if (localRaw <= 0f) continue
                val local = SplashEaseOut.transform(localRaw)
                val height = target * (0.2f + 0.8f * local)
                val cx = slot * (i + 0.5f)

                // Glow halo behind the bar.
                drawRoundRect(
                    color = Color.White.copy(alpha = 0.16f * local),
                    topLeft = Offset(cx - glowWidth / 2f, centerY - height / 2f),
                    size = Size(glowWidth, height),
                    cornerRadius = CornerRadius(glowWidth / 2f, glowWidth / 2f),
                )
                drawRoundRect(
                    color = Color.White.copy(alpha = local),
                    topLeft = Offset(cx - barWidth / 2f, centerY - height / 2f),
                    size = Size(barWidth, height),
                    cornerRadius = CornerRadius(barWidth / 2f, barWidth / 2f),
                )
            }

            // Thin sine thread, drawn ahead of the bar sweep.
            val lineProgress = splashSweep(progress, 0f, 0.72f)
            if (lineProgress > 0f) {
                val path = Path()
                val steps = 140
                for (s in 0..steps) {
                    val t = s.toFloat() / steps
                    val x = size.width * t
                    val amp = size.height * 0.30f *
                        sin(PI.toFloat() * t.coerceIn(0.02f, 0.98f)).pow(0.6f)
                    val y = centerY + amp *
                        sin(2f * PI.toFloat() * 2.15f * t - 0.7f)
                    if (s == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                val measure = PathMeasure().apply { setPath(path, false) }
                val segment = Path()
                measure.getSegment(
                    0f, measure.length * lineProgress, segment, true,
                )
                // Bright while drawing, quieter once the bars land.
                val lineAlpha = 0.75f - 0.35f * splashPhase(progress, 0.6f, 0.9f)
                drawPath(
                    segment,
                    color = Color(0xFFB8B8BE).copy(alpha = lineAlpha),
                    style = Stroke(width = 1.6.dp.toPx(), cap = StrokeCap.Round),
                )
            }
        }
    }
}
