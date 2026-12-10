package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveContentTest {
    private val running = mapOf(
        "kind" to "running",
        "title" to "修一下登录页",
        "text" to "正在工作 · 2 个对话在跑",
        "chip" to "工作中",
        "publicText" to "DSH 正在工作",
        "sinceMs" to 1_793_000_000_000L,
        "packId" to "deepy",
        "mood" to "working",
        "sessionId" to "s1",
        "host" to "local",
    )

    /** The 7-state task card Dart sends on the `taskCard` field. */
    private val taskDone = mapOf(
        "state" to "done",
        "title" to "修一下登录页",
        "chip" to "已完成",
        "publicText" to "Xagent 有任务在跑",
        "sessionId" to "s1",
        "host" to "local",
        "source" to "claude-code",
        "turn" to "1",
    )

    @Test fun readsTheAgentsActivity() {
        val c = LiveContent.fromMap(running)!!
        assertEquals(LiveContent.Kind.RUNNING, c.kind)
        assertEquals("修一下登录页", c.title)
        assertEquals("工作中", c.chip)
        assertEquals(1_793_000_000_000L, c.sinceMs)
        assertEquals("deepy", c.packId)
        assertEquals("s1", c.sessionId)
        assertTrue(c.busy)
        assertFalse(c.ending)
    }

    @Test fun readsTheTaskCardSevenStates() {
        assertEquals(LiveContent.Kind.DONE, LiveContent.fromMap(taskDone)!!.kind)
        for (state in listOf("running", "waitingApproval", "waitingInput", "failed", "stopped", "ended")) {
            val c = LiveContent.fromMap(taskDone + ("state" to state))!!
            assertEquals(LiveContent.Kind.parse(state)!!, c.kind)
        }
        // The four terminals all end with the long window; the two waits do not.
        for (state in listOf("done", "failed", "stopped", "ended")) {
            assertTrue(LiveContent.fromMap(taskDone + ("state" to state))!!.ending)
        }
        for (state in listOf("running", "waitingApproval", "waitingInput")) {
            assertFalse(LiveContent.fromMap(taskDone + ("state" to state))!!.ending)
        }
    }

    @Test fun aStateKeyWinsOverALegacyKindKey() {
        val c = LiveContent.fromMap(taskDone + ("kind" to "running"))!!
        assertEquals(LiveContent.Kind.DONE, c.kind)
        assertEquals("claude-code", c.source)
        assertEquals("1", c.turn)
    }

    @Test fun rejectsWhatDartNeverSends() {
        assertNull(LiveContent.fromMap(null))
        assertNull(LiveContent.fromMap(running - "title"))
        assertNull(LiveContent.fromMap(running + ("title" to "  ")))
        assertNull(LiveContent.fromMap(running + ("kind" to "sleeping")))
        assertNull(LiveContent.fromMap(running + ("state" to "sleeping")))
        // Phone control is native's alone: Dart can't post a 「正在操作手机」.
        assertNull(LiveContent.fromMap(running + ("kind" to "phone")))
    }

    @Test fun noPetAndNoClockAreReadAsNone() {
        val c = LiveContent.fromMap(running + ("packId" to "none") + ("sinceMs" to 0))!!
        assertNull(c.packId)
        assertNull(c.sinceMs)
    }

    @Test fun longTextIsCut() {
        val c = LiveContent.fromMap(running + ("title" to "长".repeat(500)) + ("chip" to "很长很长很长很长很长的胶囊"))!!
        assertEquals(LiveContent.TITLE_MAX, c.title.length)
        assertEquals(LiveContent.CHIP_MAX, c.chip!!.length)
    }

    @Test fun aRunsChipShowsItsClockAndTheRestTheirWords() {
        val run = LiveContent.fromMap(running)!!
        assertNull(run.chipWords)
        assertEquals("工作中", run.copy(sinceMs = null).chipWords)
        assertEquals("待确认", run.copy(kind = LiveContent.Kind.WAITING, chip = "待确认").chipWords)
        val done = run.copy(kind = LiveContent.Kind.DONE, chip = "完成")
        assertEquals("完成", done.chipWords)
        assertTrue(done.ending)
        assertFalse(done.busy)
    }

    @Test fun aRunningTaskCardStillNamesItsState() {
        // A pet run's clock takes the chip's place while it counts up; a task card's state word
        // is the point of the compact island, so it stays on even with a chronometer running.
        val card = LiveContent.fromMap(taskDone + ("state" to "running") + ("chip" to "工作中") + ("sinceMs" to 1_793_000_000_000L))!!
        assertTrue(card.isTaskCard)
        assertEquals("工作中", card.chipWords)
        // The same clock on the pet path suppresses the word.
        assertNull(LiveContent.fromMap(running)!!.chipWords)
    }

    @Test fun theTwoWaitsBothShowTheirWord() {
        val approval = LiveContent.fromMap(running + ("state" to "waitingApproval") + ("chip" to "待审批"))!!
        val input = LiveContent.fromMap(running + ("state" to "waitingInput") + ("chip" to "待回答"))!!
        assertEquals("待审批", approval.chipWords)
        assertEquals("待回答", input.chipWords)
    }

    @Test fun phoneControlOutranksBothSources() {
        val agent = LiveContent.fromMap(running)!!
        val card = LiveContent.fromMap(taskDone)!!
        val phone = LiveContent(LiveContent.Kind.PHONE, "DSH 正在操作手机", "点击「发送」", "操作中", "DSH 正在操作手机")
        assertSame(phone, LiveContent.pick(taskCard = card, agent = agent, phone = phone))
        // Absent phone: the task card outranks the pet mood.
        assertSame(card, LiveContent.pick(taskCard = card, agent = agent, phone = null))
        assertSame(agent, LiveContent.pick(taskCard = null, agent = agent, phone = null))
        assertNull(LiveContent.pick(taskCard = null, agent = null, phone = null))
    }

    @Test fun theTerminalWindowIsOneHour() {
        // Spec §3: align the terminal window with iOS's one-hour default. A
        // finished card stays tappable for an hour, not fifteen seconds.
        assertEquals(3_600_000L, LiveActivity.ENDING_TIMEOUT_MS)
        assertEquals(10 * 60_000L, LiveActivity.TIMEOUT_MS)
    }

    @Test fun xiaomiFocusTemplate() {
        val c = LiveContent.fromMap(running + ("kind" to "waiting") + ("chip" to "待确认") + ("text" to "运行：git push"))!!
        @Suppress("UNCHECKED_CAST")
        val v2 = (Json.parse(XiaomiFocus.param(c)) as Map<String, Any?>)["param_v2"] as Map<String, Any?>
        assertEquals("dsh_live_waiting", v2["business"])
        assertEquals(true, v2["updatable"])
        assertEquals(false, v2["enableFloat"])
        assertEquals("待确认", v2["aodTitle"])
        @Suppress("UNCHECKED_CAST")
        val island = v2["param_island"] as Map<String, Any?>
        val big = (island["bigIslandArea"] as Map<*, *>)["imageTextInfoLeft"] as Map<*, *>
        assertEquals(XiaomiFocus.PIC_ICON, (big["picInfo"] as Map<*, *>)["pic"])
        assertEquals("待确认", (big["textInfo"] as Map<*, *>)["title"])
        val base = v2["baseInfo"] as Map<*, *>
        assertEquals("修一下登录页", base["title"])
        assertEquals("运行：git push", base["content"])
    }

    @Test fun xiaomiFocusTemplateStaysWithinItsCap() {
        val huge = LiveContent(LiveContent.Kind.WAITING, "题".repeat(LiveContent.TITLE_MAX), "字".repeat(5000), "待确认", "x")
        val json = XiaomiFocus.param(huge)
        assertTrue(json.toByteArray(Charsets.UTF_8).size <= XiaomiFocus.PARAM_MAX_BYTES)
        Json.parse(json)
    }

    @Test fun xiaomiFocusTemplateIncludesTaskCardSemanticColors() {
        val done = LiveContent.fromMap(taskDone + ("chip" to "已完成"))!!
        @Suppress("UNCHECKED_CAST")
        val doneV2 = (Json.parse(XiaomiFocus.param(done)) as Map<String, Any?>)["param_v2"] as Map<String, Any?>
        val doneText = ((doneV2["param_island"] as Map<*, *>)["bigIslandArea"] as Map<*, *>)["imageTextInfoLeft"] as Map<*, *>
        assertEquals("#22C55E", (doneText["textInfo"] as Map<*, *>)["colorTitle"])
        assertEquals("#22C55E", (doneText["textInfo"] as Map<*, *>)["colorTitleDark"])

        val failed = LiveContent.fromMap(taskDone + ("state" to "failed") + ("chip" to "出错了"))!!
        @Suppress("UNCHECKED_CAST")
        val failV2 = (Json.parse(XiaomiFocus.param(failed)) as Map<String, Any?>)["param_v2"] as Map<String, Any?>
        val failText = ((failV2["param_island"] as Map<*, *>)["bigIslandArea"] as Map<*, *>)["imageTextInfoLeft"] as Map<*, *>
        assertEquals("#EF4444", (failText["textInfo"] as Map<*, *>)["colorTitle"])
    }
}
