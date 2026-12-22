package app.themis.player

import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * 0.5.15 DJ pools proof: (1) DjPools.parseFeed consumes the
 * exact server shape GET /dj/feed?sets=4&talk=... ->
 * sets[] {n, items, counts, diagnostic, commentary, speak} +
 * flat items (dj_pool/dj_set) + diagnostics list; speak=false
 * honoured; (2) Settings DJ talk Off/Less/Normal chips persist
 * to Api.djTalkMode. Live /dj/feed + Brian/TTS voice are
 * phone-only; emulator proves parse + setting.
 */
@RunWith(AndroidJUnit4::class)
class DjPools015ProofTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val device: UiDevice
        get() = UiDevice.getInstance(
            InstrumentationRegistry.getInstrumentation())

    private fun has(tag: String) =
        compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()

    private fun waitTag(tag: String, timeoutMs: Long = 30_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (has(tag)) return true
            Thread.sleep(500)
        }
        return false
    }

    private fun shot(name: String) {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(ctx.getExternalFilesDir(null), "proof")
            .apply { mkdirs() }
        device.takeScreenshot(File(dir, "$name.png"))
        println("PROOF_015_DJPOOLS_SHOT $name")
    }

    @Test
    fun djFeedParseAndTalkSetting() {
        // (1) Exact server shape.
        fun row(id: String, vid: String, pool: String, set: Int) =
            """{"id":"$id","title":"Song $id","artist":"Artist $id",""" +
            """"video_id":"$vid","duration_ms":200000,""" +
            """"dj_pool":"$pool","dj_set":$set,"liked":false}"""
        val json = JSONObject(
            """{"sets":[""" +
            """{"n":1,"commentary":"Set one line.","speak":true,""" +
            """"diagnostic":"set 1: familiar 1 / forgotten 1 / new 2, blocked-24h 49",""" +
            """"counts":{"familiar":1,"forgotten":1,"new":2},""" +
            """"items":[${row("a", "vid00000001", "familiar", 1)},""" +
            """${row("b", "vid00000002", "new", 1)}]},""" +
            """{"n":2,"commentary":"Set two line.","speak":false,""" +
            """"diagnostic":"set 2: familiar 1 / forgotten 1 / new 1, blocked-24h 49",""" +
            """"counts":{"familiar":1,"forgotten":1,"new":1},""" +
            """"items":[${row("c", "vid00000003", "forgotten", 2)}]}],""" +
            """"items":[${row("a", "vid00000001", "familiar", 1)}],""" +
            """"diagnostics":["set 1: familiar 1 / forgotten 1 / new 2, blocked-24h 49"],""" +
            """"blocked_24h":49,"talk":"less"}""")
        val plan = DjPools.parseFeed(json)
        println("PROOF_015_DJPOOLS sets=${plan.sets.size} " +
            "tracks=${plan.tracks.size} " +
            "s1=${plan.sets.getOrNull(0)} s2=${plan.sets.getOrNull(1)}")
        assertEquals(2, plan.sets.size)
        assertEquals(3, plan.tracks.size)
        assertEquals(1, plan.sets[0].number)
        assertEquals("Set one line.", plan.sets[0].commentary)
        assertTrue(plan.sets[0].speak)
        assertTrue(plan.sets[0].diagnostic?.contains("blocked-24h 49")
            == true)
        assertEquals(2, plan.sets[1].number)
        assertTrue("speak=false must be honoured", !plan.sets[1].speak)
        println("PROOF_015_DJPOOLS parse ok")

        // (2) Settings DJ talk chips persist.
        Thread.sleep(3000)
        runCatching {
            if (compose.onAllNodesWithText("Later")
                    .fetchSemanticsNodes().isNotEmpty()) {
                compose.onAllNodesWithText("Later")[0].performClick()
                Thread.sleep(800)
            }
        }
        assertTrue("tab_you missing", waitTag("tab_you", 60_000))
        compose.onNodeWithTag("tab_you").performClick()
        // Settings rows live far down the You list: hunt by swipe.
        val w = device.displayWidth; val h = device.displayHeight
        val end = System.currentTimeMillis() + 120_000
        while (System.currentTimeMillis() < end &&
            !has("settings_dj_talk_less")) {
            device.swipe(w / 2, (h * 0.78).toInt(),
                w / 2, (h * 0.35).toInt(), 24)
            Thread.sleep(1200)
        }
        assertTrue("settings_dj_talk_less missing",
            has("settings_dj_talk_less"))
        runCatching {
            compose.onNodeWithTag("settings_dj_talk_less")
                .performScrollTo()
        }
        Thread.sleep(800)
        shot("015-dj-talk-settings")
        fun tapChip(tag: String, want: String) {
            val end = System.currentTimeMillis() + 30_000
            while (System.currentTimeMillis() < end &&
                Api.djTalkMode != want) {
                runCatching {
                    compose.onNodeWithTag(tag, useUnmergedTree = true)
                        .performSemanticsAction(
                            SemanticsActions.OnClick) { it() }
                }
                Thread.sleep(1200)
            }
            assertEquals(want, Api.djTalkMode)
        }
        tapChip("settings_dj_talk_less", "less")
        tapChip("settings_dj_talk_normal", "normal")
        println("PROOF_015_DJPOOLS talk_setting ok")
        println("PROOF_015_DJPOOLS_DONE")
    }
}
