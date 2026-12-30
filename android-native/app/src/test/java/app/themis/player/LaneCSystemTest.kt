package app.themis.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Lane C system: cover decode buckets, notification art
 *  cap, updater size cap. Pure logic, JVM only. */
class LaneCSystemTest {

    @Test
    fun coverBucketCapsRowArt() {
        // 44dp row at density 3 = 132px -> 256 bucket max,
        // never 1024/1280 source art.
        assertEquals(128, coverBucketPx(120))
        assertEquals(256, coverBucketPx(132))
        assertEquals(256, coverBucketPx(256))
        assertEquals(384, coverBucketPx(300))
        assertEquals(512, coverBucketPx(500))
        assertEquals(768, coverBucketPx(700))
        assertEquals(1024, coverBucketPx(936))
        assertEquals(1280, coverBucketPx(2000))
        assertEquals(384, coverBucketPx(0))
    }

    @Test
    fun notificationArtScalesTallCropDown() {
        // Session lockscreen bitmap 960x1280 -> notification
        // copy capped at 256 on the long edge, aspect kept.
        val (w, h) = ThemisMediaNotificationProvider
            .scaledSize(960, 1280, 256)
        assertEquals(192, w)
        assertEquals(256, h)
        // Small art passes through untouched.
        assertEquals(
            200 to 200,
            ThemisMediaNotificationProvider
                .scaledSize(200, 200, 256),
        )
        assertEquals(
            0 to 0,
            ThemisMediaNotificationProvider.scaledSize(0, 0, 256),
        )
    }

    @Test
    fun updaterSizeCapIsSane() {
        // ~5MB APK today; cap must clear it with headroom but
        // still stop a runaway download.
        assertTrue(InAppUpdater.MAX_APK_BYTES > 10L * 1024 * 1024)
        assertTrue(InAppUpdater.MAX_APK_BYTES <= 100L * 1024 * 1024)
    }
}
