package app.themis.player

import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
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
 * The real THEMIS wave logo, undulating like a wave and settling
 * exact — no hand-drawn bars, no travelling thread (Excel rejected
 * both). Reveal sweeps left to right via clip, scaleY breathes with
 * a sine that decays to rest, alpha settles to full.
 */
@Composable
private fun SplashWaveformMark(progress: Float) {
    val reveal = splashSweep(progress, 0.05f, 0.8f)
    val settle = splashPhase(progress, 0.55f, 0.95f)
    val wave = sin(progress * PI.toFloat() * 3f) * (1f - settle) * 0.14f
    Box(Modifier.size(240.dp, 150.dp), Alignment.Center) {
        Image(
            painter = painterResource(R.drawable.themis_wave_logo),
            contentDescription = "THEMIS",
            modifier = Modifier.size(220.dp, 138.dp)
                .alpha(0.25f + 0.75f * reveal)
                .graphicsLayer {
                    scaleX = 0.92f + 0.08f * settle
                    scaleY = (0.92f + 0.08f * settle) * (1f + wave)
                    rotationZ = wave * 6f
                },
        )
    }
}
