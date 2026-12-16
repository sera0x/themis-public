package app.themis.player

import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

private val SplashEaseOut = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

/** Eased 0..1 slice of the overall splash timeline. */
private fun splashPhase(progress: Float, start: Float, end: Float): Float {
    val raw = ((progress - start) / (end - start)).coerceIn(0f, 1f)
    return SplashEaseOut.transform(raw)
}

/**
 * Opening animation: a black overlay above the already-composing app,
 * so session checks and first loads run underneath and are never
 * blocked by it. ~1.2s: the logo strokes draw on like a wave,
 * waveform bars grow left to right, and the THEMIS letters tighten
 * into place before the overlay fades out. Tap anywhere to skip.
 * With the system animator scale at 0 (reduced motion) the finished
 * mark is shown statically and simply fades. Nothing here touches
 * playback, so opening the app never autoplays.
 *
 * [proofProgress] / [proofReducedMotion] are emulator-proof hooks
 * (same pattern as force_social_hidden): they freeze one frame so CI
 * can screenshot start/mid/end deterministically. Normal launches
 * never set them.
 */
@Composable
fun OpeningSplashOverlay(
    fontFamily: FontFamily,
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

    LaunchedEffect(Unit) {
        if (proofProgress != null) return@LaunchedEffect
        if (reducedMotion) {
            delay(380)
            fade.animateTo(0f, tween(240, easing = LinearEasing))
        } else {
            progress.animateTo(1f, tween(1200, easing = LinearEasing))
        }
        visible = false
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
                        fade.animateTo(0f, tween(140, easing = LinearEasing))
                        visible = false
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            SplashLogo(p)
            Spacer(Modifier.height(16.dp))
            SplashWaveformBars(p)
            Spacer(Modifier.height(20.dp))
            SplashWordmark(p, fontFamily)
        }
    }
}

/**
 * The THEMIS mark redrawn as its three wave strokes (top arch,
 * diagonal through both nodes, bottom arch), each revealed with a
 * path segment so it draws on left to right. Node ellipses scale in
 * as the strokes reach them.
 */
@Composable
private fun SplashLogo(progress: Float) {
    Canvas(Modifier.size(168.dp, 104.dp)) {
        val sx = size.width / 160f
        val sy = size.height / 100f
        fun pt(x: Float, y: Float) = Offset(x * sx, y * sy)

        fun strokePath(
            start: Offset,
            curves: List<FloatArray>,
        ): Path = Path().apply {
            moveTo(start.x, start.y)
            curves.forEach { c ->
                cubicTo(
                    c[0] * sx, c[1] * sy,
                    c[2] * sx, c[3] * sy,
                    c[4] * sx, c[5] * sy,
                )
            }
        }

        val bottomArch = strokePath(
            pt(14f, 52f),
            listOf(
                floatArrayOf(26f, 59f, 36f, 62f, 48f, 62f),
                floatArrayOf(64f, 62f, 76f, 74f, 90f, 84f),
                floatArrayOf(108f, 96f, 132f, 92f, 147f, 70f),
            ),
        )
        val diagonal = strokePath(
            pt(14f, 84f),
            listOf(
                floatArrayOf(24f, 73f, 34f, 65f, 48f, 62f),
                floatArrayOf(70f, 57f, 90f, 50f, 112f, 44f),
                floatArrayOf(126f, 39f, 138f, 29f, 147f, 17f),
            ),
        )
        val topArch = strokePath(
            pt(13f, 37f),
            listOf(
                floatArrayOf(34f, 10f, 58f, 5f, 78f, 22f),
                floatArrayOf(92f, 34f, 100f, 42f, 112f, 44f),
                floatArrayOf(126f, 47f, 138f, 59f, 147f, 73f),
            ),
        )

        fun drawOn(path: Path, fraction: Float) {
            if (fraction <= 0f) return
            val measure = PathMeasure().apply { setPath(path, false) }
            val segment = Path()
            measure.getSegment(0f, measure.length * fraction, segment, true)
            drawPath(
                segment,
                color = Color.White,
                style = Stroke(width = 9.dp.toPx(), cap = StrokeCap.Round),
            )
        }

        drawOn(bottomArch, splashPhase(progress, 0.04f, 0.72f))
        drawOn(diagonal, splashPhase(progress, 0.10f, 0.80f))
        drawOn(topArch, splashPhase(progress, 0.16f, 0.86f))

        fun node(cx: Float, cy: Float, scale: Float) {
            if (scale <= 0f) return
            val w = 36f * sx * scale
            val h = 19f * sy * scale
            drawOval(
                color = Color.White.copy(alpha = scale),
                topLeft = Offset(cx * sx - w / 2f, cy * sy - h / 2f),
                size = Size(w, h),
            )
        }
        node(48f, 62f, splashPhase(progress, 0.30f, 0.48f))
        node(112f, 44f, splashPhase(progress, 0.52f, 0.70f))
    }
}

/** Waveform bars growing in sequence, heights following a wave. */
@Composable
private fun SplashWaveformBars(progress: Float) {
    val bars = 19
    Row(
        Modifier.height(30.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        repeat(bars) { i ->
            val envelope = 0.35f + 0.65f * sin(PI.toFloat() * i / (bars - 1))
            val wave = 0.45f + 0.55f * abs(sin(i * 0.85f))
            val target = 6f + 22f * envelope * wave
            val local = splashPhase(progress, i * 0.018f, i * 0.018f + 0.28f)
            Box(
                Modifier
                    .width(3.dp)
                    .height(maxOf(2f, target * local).dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(Color.White.copy(alpha = 0.25f + 0.75f * local))
            )
        }
    }
}

/** THEMIS letters start spread and faint, then tighten into place. */
@Composable
private fun SplashWordmark(progress: Float, fontFamily: FontFamily) {
    Row {
        "THEMIS".forEachIndexed { index, letter ->
            val local = splashPhase(
                progress,
                0.34f + index * 0.035f,
                0.88f,
            )
            val spread = (1f - local) * 15f
            Text(
                letter.toString(),
                color = Color.White,
                fontFamily = fontFamily,
                fontSize = 36.sp,
                fontWeight = FontWeight.ExtraBold,
                modifier = Modifier
                    .offset(
                        x = ((index - 2.5f) * spread).dp,
                        y = ((1f - local) * 6f).dp,
                    )
                    .alpha(0.12f + 0.88f * local),
            )
        }
    }
}
