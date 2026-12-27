package app.themis.player

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import kotlin.math.abs
import kotlin.random.Random

/**
 * Bundle190 gradient covers, style A "Mesh Bloom" everywhere
 * (Excel pick Dec 27). Same palettes + seeds as the generated
 * covers-final manifest (GRADIENT-COVERS.md): 5 colour points
 * radial-blended over a dark base anchor, screen-bloom feel,
 * deterministic grain. Compose Canvas renderer = offline
 * fallback + user playlists (seed from playlist seed string,
 * palette picked by hash), so every artless playlist keeps its
 * own stable gradient across launches. No borders, no pills;
 * labels stay below the tile in rows.
 */
object GradientCovers {
    // key -> (palette dark/mid/vivid/light, manifest seed)
    val palettes: Map<String, Pair<List<Color>, Int>> = mapOf(
        "blend" to (listOf(
            Color(8, 20, 28), Color(0, 90, 80),
            Color(0, 200, 160), Color(190, 255, 190)) to 11),
        "circle" to (listOf(
            Color(16, 8, 40), Color(70, 20, 140),
            Color(200, 60, 220), Color(255, 200, 240)) to 22),
        "liked" to (listOf(
            Color(30, 4, 20), Color(140, 10, 60),
            Color(255, 60, 110), Color(255, 210, 220)) to 33),
        "rediscover" to (listOf(
            Color(24, 14, 4), Color(150, 70, 10),
            Color(255, 150, 40), Color(255, 235, 190)) to 44),
        "daily" to (listOf(
            Color(4, 16, 44), Color(10, 70, 180),
            Color(40, 190, 255), Color(210, 245, 255)) to 55),
        "repeat" to (listOf(
            Color(10, 26, 10), Color(30, 110, 40),
            Color(140, 230, 90), Color(240, 255, 210)) to 66),
    )

    /** Map a PlaylistCover seed / smart key / name to a cover key. */
    fun keyFor(seed: String, name: String = ""): String? {
        val s = (seed + " " + name).lowercase()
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

@Composable
fun GradientCover(
    coverKey: String? = null,
    seed: String = coverKey ?: "themis",
    modifier: Modifier = Modifier,
) {
    val keys = remember { GradientCovers.palettes.keys.toList() }
    val (palette, manifestSeed) = remember(coverKey, seed) {
        GradientCovers.palettes[coverKey]
            ?: GradientCovers.palettes.getValue(
                keys[abs(stableCoverHash(seed)) % keys.size])
    }
    // Deterministic point layout per key/seed: same cover on
    // every launch and phone, user playlists differ by seed.
    val points = remember(coverKey, seed, manifestSeed) {
        val rnd = Random(
            (manifestSeed * 1_000_003L) xor
                stableCoverHash(seed).toLong())
        List(5) {
            Triple(
                0.08f + rnd.nextFloat() * 0.84f,
                0.08f + rnd.nextFloat() * 0.84f,
                0.55f + rnd.nextFloat() * 0.75f)
        }
    }
    val grain = remember(coverKey, seed) {
        val rnd = Random(stableCoverHash(seed) xor 0x5EED)
        List(420) {
            Triple(rnd.nextFloat(), rnd.nextFloat(),
                rnd.nextFloat())
        }
    }
    Canvas(modifier.testTag("gradient_cover_${coverKey ?: "seed"}")) {
        val w = size.width; val h = size.height
        if (w <= 0f || h <= 0f) return@Canvas
        // Dark base anchor.
        drawRect(palette[0])
        // Mesh bloom: vivid/mid/light points radial-blended.
        val stops = listOf(
            palette[2], palette[1], palette[3],
            palette[2], palette[1])
        points.forEachIndexed { i, (fx, fy, fr) ->
            val c = stops[i % stops.size]
            val radius = maxOf(w, h) * fr
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        c.copy(alpha = 0.92f),
                        c.copy(alpha = 0.45f),
                        Color.Transparent),
                    center = Offset(w * fx, h * fy),
                    radius = radius),
                radius = radius,
                center = Offset(w * fx, h * fy))
        }
        // Soft dark anchor bottom-left keeps title contrast.
        drawRect(
            brush = Brush.linearGradient(
                colors = listOf(
                    Color.Transparent,
                    palette[0].copy(alpha = 0.55f)),
                start = Offset(w * 0.35f, 0f),
                end = Offset(0f, h)))
        // Baked grain kills OLED banding (manifest recipe).
        grain.forEach { (fx, fy, v) ->
            drawCircle(
                color = if (v > 0.5f)
                    Color.White.copy(alpha = 0.05f)
                else Color.Black.copy(alpha = 0.06f),
                radius = maxOf(0.7f, w * 0.0022f),
                center = Offset(w * fx, h * fy))
        }
    }
}
