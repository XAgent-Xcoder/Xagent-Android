package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.R
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The task card's icons come from Xagent-IOS (commit 62c41a8): the two-tone brand X
 * (`xagent_mark.png`, shown original) and seven single-color state templates
 * (`state_*.png`, tinted per state). The hex values are the iOS live-activity spec's,
 * so the island and the card read the same. Pure, so the JVM tests cover it.
 */
class LiveActivityResourcesTest {
    private fun taskCard(kind: LiveContent.Kind) = LiveContent(
        kind = kind,
        title = "修一下登录页",
        text = "x",
        chip = "x",
        publicText = "Xagent 有任务在跑",
        isTaskCard = true,
        turn = "1",
    )

    @Test fun allTaskCardAssetsExistInTheSourceTree() {
        // The brand mark, the white vector, and the seven state templates.
        val res = "src/main/res/drawable/"
        val names = listOf(
            "xagent_mark.png",
            "xagent_mono.xml",
            "state_running.png",
            "state_approval.png",
            "state_question.png",
            "state_done.png",
            "state_failed.png",
            "state_stopped.png",
            "state_ended.png",
        )
        for (name in names) {
            assertTrue("$res$name missing", File(res + name).exists())
        }
    }

    @Test fun everyTaskCardStateMapsToItsIconAndColor() {
        assertEquals(R.drawable.state_running, taskCard(LiveContent.Kind.RUNNING).stateIconRes())
        assertEquals(0xFF5CBFFF.toInt(), taskCard(LiveContent.Kind.RUNNING).statusColor())

        assertEquals(R.drawable.state_approval, taskCard(LiveContent.Kind.WAITING_APPROVAL).stateIconRes())
        assertEquals(0xFFFFC74D.toInt(), taskCard(LiveContent.Kind.WAITING_APPROVAL).statusColor())

        assertEquals(R.drawable.state_question, taskCard(LiveContent.Kind.WAITING_INPUT).stateIconRes())
        assertEquals(0xFFC79AFF.toInt(), taskCard(LiveContent.Kind.WAITING_INPUT).statusColor())

        assertEquals(R.drawable.state_done, taskCard(LiveContent.Kind.DONE).stateIconRes())
        assertEquals(0xFF22C55E.toInt(), taskCard(LiveContent.Kind.DONE).statusColor())

        assertEquals(R.drawable.state_failed, taskCard(LiveContent.Kind.FAILED).stateIconRes())
        assertEquals(0xFFEF4444.toInt(), taskCard(LiveContent.Kind.FAILED).statusColor())

        assertEquals(R.drawable.state_stopped, taskCard(LiveContent.Kind.STOPPED).stateIconRes())
        assertEquals(0xFFD9D9D9.toInt(), taskCard(LiveContent.Kind.STOPPED).statusColor())

        assertEquals(R.drawable.state_ended, taskCard(LiveContent.Kind.ENDED).stateIconRes())
        assertEquals(0xFF999999.toInt(), taskCard(LiveContent.Kind.ENDED).statusColor())
    }

    @Test fun onlyTaskCardsCarryAStateIconThePetPathKeepsItsOwn() {
        val pet = LiveContent(LiveContent.Kind.RUNNING, "t", "x", null, "p", packId = "deepy")
        assertNull(pet.stateIconRes())
        assertNull(pet.statusColor())
        val phone = LiveContent(LiveContent.Kind.PHONE, "t", "x", null, "p")
        assertNull(phone.stateIconRes())
    }

    @Test fun fromMapMarksTheStateBranchAsATaskCard() {
        val card = LiveContent.fromMap(mapOf("state" to "done", "title" to "t", "turn" to "1"))!!
        assertTrue(card.isTaskCard)
        val mood = LiveContent.fromMap(mapOf("kind" to "running", "title" to "t"))!!
        assertEquals(false, mood.isTaskCard)
    }

    @Test fun staleRepostStopsAfterOneHourWithoutRealUpdate() {
        assertEquals(false, LiveActivity.shouldStopStaleRepost(10_000L, 0L))
        assertEquals(false, LiveActivity.shouldStopStaleRepost(LiveActivity.MAX_STALE_REPOST_MS, 1L))
        assertEquals(true, LiveActivity.shouldStopStaleRepost(LiveActivity.MAX_STALE_REPOST_MS + 1L, 1L))
        assertEquals(true, LiveActivity.shouldStopStaleRepost(LiveActivity.MAX_STALE_REPOST_MS + 60_000L, 1L))
    }
}
