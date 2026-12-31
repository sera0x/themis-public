package app.themis.player

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * 0.5.56 gradient covers: 1:1 port of iOS GradientCover.swift
 * (build212) so the same key renders the same Mesh Bloom cover
 * on both phones. Every constant below is copied from the
 * Swift source, not re-invented:
 *  - 12 palettes (6 smart + 6 mood), [dark, mid, vivid, light]
 *  - seed = FNV-1a over "themis-cover:" + key (Swift's exact
 *    offset/prime constants, overflow arithmetic)
 *  - point jitter = the Swift LCG, +/-0.07 around the five
 *    fixed points, clamped 0.05..0.95
 *  - colour order [vivid, mid, dark, vivid, light]
 *  - radial radius 0.72 * size, solid -> transparent
 *  - dark anchor: linear (0.85,0.25) -> (0.1,1), pal[0] @ 0.72
 *  - grain: 900 white 1.2px rects, alpha <= 0.07, overlay
 *    blend, seeded key + ":grain"
 *  - user playlist: sorted 12 keys, seed % 12 picks palette
 *  - mood tile: fixed palette + THEMIS/title/sub on the tile
 * No borders, no pills; row labels stay below the tile.
 */
object GradientCovers {
    // key -> palette [dark, mid, vivid, light] (iOS exact RGB).
    val palettes: Map<String, List<Color>> = mapOf(
        // iOS build215: Blend went black/grey/white Mesh Bloom
        // with Circle (was teal/green). Same neutral palette.
        "blend" to listOf(
            Color(14, 14, 16), Color(64, 64, 70),
            Color(168, 168, 178), Color(245, 245, 248)),
        // 0.5.58 (Excel Dec 30): Circle is black/grey/white
        // Mesh Bloom on Android -- never purple, never green.
        // Deliberate divergence from the iOS purple palette
        // (16,8,40)/(70,20,140)/(200,60,220)/(255,200,240);
        // same-hue neutral fade dark -> mid -> vivid -> light.
        "circle" to listOf(
            Color(14, 14, 16), Color(64, 64, 70),
            Color(168, 168, 178), Color(245, 245, 248)),
        "liked" to listOf(
            Color(30, 4, 20), Color(140, 10, 60),
            Color(255, 60, 110), Color(255, 210, 220)),
        "rediscover" to listOf(
            Color(24, 14, 4), Color(150, 70, 10),
            Color(255, 150, 40), Color(255, 235, 190)),
        "daily" to listOf(
            Color(4, 16, 44), Color(10, 70, 180),
            Color(40, 190, 255), Color(210, 245, 255)),
        "repeat" to listOf(
            Color(10, 26, 10), Color(30, 110, 40),
            Color(140, 230, 90), Color(240, 255, 210)),
        // Mood tiles: one fixed palette per mood (iOS bundle191).
        "slow-morning" to listOf(
            Color(26, 16, 8), Color(150, 80, 30),
            Color(255, 170, 80), Color(255, 240, 210)),
        "locked-in" to listOf(
            Color(6, 14, 26), Color(20, 70, 140),
            Color(60, 160, 255), Color(210, 240, 255)),
        "night-drive" to listOf(
            Color(8, 6, 26), Color(50, 30, 140),
            Color(140, 80, 255), Color(240, 220, 255)),
        "heartbreak" to listOf(
            Color(26, 6, 18), Color(120, 20, 70),
            Color(255, 80, 150), Color(255, 220, 235)),
        "gym-mode" to listOf(
            Color(20, 8, 4), Color(160, 50, 10),
            Color(255, 110, 40), Color(255, 235, 200)),
        "afrobeats-heat" to listOf(
            Color(8, 22, 10), Color(20, 120, 50),
            Color(80, 220, 110), Color(235, 255, 210)),
    )

    /** Swift GradientCover.seed(for:): FNV-1a, exact constants.
     *  Long overflow wraps exactly like Swift UInt64 &*. */
    fun seedFor(key: String): Long {
        // 0xcbf29ce484222325 as a signed Long (iOS exact;
        // the decimal form overflowed Long and a dropped
        // digit here seeded every cover differently).
        var h = -3750763034362895579L
        for (byte in ("themis-cover:" + key).toByteArray(Charsets.UTF_8)) {
            h = (h xor (byte.toLong() and 0xFF)) * 1099511628211L
        }
        return h
    }

    /** Palette for [key]: fixed when known, else the iOS user-
     *  playlist rule (sorted keys, unsigned seed % 12). */
    fun paletteFor(key: String): List<Color> =
        palettes[key] ?: run {
            val keys = palettes.keys.sorted()
            val idx = java.lang.Long.remainderUnsigned(
                seedFor(key), keys.size.toLong()).toInt()
            palettes.getValue(keys[idx])
        }

    /** Map a PlaylistCover seed / smart key / name to a cover key. */
    fun keyFor(seed: String, name: String = ""): String? {
        val s = (seed + " " + name).lowercase()
        // Exact mood keys first (seed "mood:slow-morning" etc.).
        for (mood in listOf("slow-morning", "locked-in",
                "night-drive", "heartbreak", "gym-mode",
                "afrobeats-heat")) {
            if (mood in s) return mood
        }
        return when {
            "blend" in s -> "blend"
            "circle" in s -> "circle"
            "liked" in s -> "liked"
            "rediscover" in s -> "rediscover"
            "repeat" in s -> "repeat"
            "daily" in s || "made for you" in s ||
                "made_for_you" in s -> "daily"
            else -> null
        }
    }
}

/** Swift LCG step shared by jitter + grain. */
private fun lcgNext(rng: Long): Long =
    rng * 6364136223846793005L + 1442695040888963407L

@Composable
fun GradientCover(
    coverKey: String? = null,
    seed: String = coverKey ?: "themis",
    modifier: Modifier = Modifier,
    // iOS title/sub: mood tiles carry THEMIS + name + sub on
    // the tile itself; nil = clean art, label below in rows.
    title: String? = null,
    sub: String? = null,
    // User playlist sampled palette [dark, mid, vivid, light].
    palette: List<Color>? = null,
) {
    // iOS seeds everything from the key alone. A known coverKey
    // IS the key; an artless user playlist seeds from its seed
    // string (its id-bearing key), same rule both phones.
    val key = coverKey ?: seed
    val pal = remember(key, palette) {
        palette?.takeIf { it.size >= 4 }
            ?: GradientCovers.paletteFor(key)
    }
    // Five fixed points + LCG jitter, Swift order (x then y
    // per point), clamped 0.05..0.95.
    val points = remember(key) {
        var rng = GradientCovers.seedFor(key)
        fun jitter(): Double {
            rng = lcgNext(rng)
            return ((rng ushr 33) % 1000).toDouble() / 1000.0 *
                0.14 - 0.07
        }
        listOf(
            0.18 to 0.15, 0.85 to 0.22, 0.25 to 0.85,
            0.88 to 0.88, 0.52 to 0.48,
        ).map { (x, y) ->
            (x + jitter()).coerceIn(0.05, 0.95).toFloat() to
                (y + jitter()).coerceIn(0.05, 0.95).toFloat()
        }
    }
    // Grain: 900 rects, x/y/alpha from the same LCG stream
    // seeded key + ":grain" (Swift grain()).
    val grain = remember(key) {
        var rng = GradientCovers.seedFor(key + ":grain")
        List(900) {
            rng = lcgNext(rng)
            val x = ((rng ushr 33) % 10000).toFloat() / 10000f
            rng = lcgNext(rng)
            val y = ((rng ushr 33) % 10000).toFloat() / 10000f
            val a = ((rng ushr 20) % 100).toFloat() / 100f * 0.07f
            Triple(x, y, a)
        }
    }
    Box(modifier.testTag("gradient_cover_${coverKey ?: "seed"}")) {
        Canvas(Modifier.fillMaxSize()) {
            val w = size.width; val h = size.height
            if (w <= 0f || h <= 0f) return@Canvas
            val s = minOf(w, h)
            // Dark base.
            drawRect(pal[0])
            // Mesh bloom: [vivid, mid, dark, vivid, light],
            // radius 0.72 * size, solid -> transparent.
            val cols = listOf(pal[2], pal[1], pal[0], pal[2], pal[3])
            points.forEachIndexed { i, (fx, fy) ->
                val center = Offset(w * fx, h * fy)
                val radius = s * 0.72f
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(cols[i], Color.Transparent),
                        center = center, radius = radius),
                    radius = radius, center = center)
            }
            // Dark anchor bottom-left so type sits readable:
            // (0.85, 0.25) -> (0.1, 1), pal[0] at 0.72 alpha.
            drawRect(
                brush = Brush.linearGradient(
                    colors = listOf(
                        Color.Transparent,
                        pal[0].copy(alpha = 0.72f)),
                    start = Offset(w * 0.85f, h * 0.25f),
                    end = Offset(w * 0.1f, h)))
            // Seeded monochromatic grain, overlay blend,
            // 1.2px white rects (Swift Canvas grain).
            grain.forEach { (fx, fy, a) ->
                drawRect(
                    color = Color.White.copy(alpha = a),
                    topLeft = Offset(w * fx, h * fy),
                    size = Size(1.2f, 1.2f),
                    blendMode = BlendMode.Overlay)
            }
        }
        if (title != null) {
            // iOS tile type, scaled off tile size: THEMIS
            // 0.034, title 0.105 semibold, sub 0.042,
            // padding 0.07, spacing 0.012 (fractions of s).
            val density = LocalDensity.current
            androidx.compose.foundation.layout.BoxWithConstraints(
                Modifier.fillMaxSize()) {
                val sDp = minOf(maxWidth, maxHeight)
                val sPx = with(density) { sDp.toPx() }
                fun fracSp(f: Float) =
                    with(density) { (sPx * f).toSp() }
                Column(
                    Modifier.fillMaxSize()
                        .padding(sDp * 0.07f)) {
                    Text(
                        "T H E M I S",
                        color = Color.White.copy(alpha = 0.85f),
                        fontSize = fracSp(0.034f),
                        fontWeight = FontWeight.Medium,
                        maxLines = 1)
                    Spacer(Modifier.weight(1f))
                    Text(
                        title, color = Color.White,
                        fontSize = fracSp(0.105f),
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    if (sub != null) {
                        Spacer(Modifier.padding(
                            top = sDp * 0.012f))
                        Text(
                            sub,
                            color = Color.White.copy(alpha = 0.8f),
                            fontSize = fracSp(0.042f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
