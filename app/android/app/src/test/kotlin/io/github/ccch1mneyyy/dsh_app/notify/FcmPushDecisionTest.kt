package io.github.ccch1mneyyy.dsh_app.notify

import org.junit.Assert.*
import org.junit.Test

/**
 * Every branch of the offline push verdict, driven with a fake clock and no
 * Android types: a push is applied only when its runRef was tracked under
 * this account, it is not expired, and its revision is strictly newer than
 * the highest one seen while connected.
 */
class FcmPushDecisionTest {

    private val stored = FcmPushDecision.Stored(
        account = "acc-1",
        host = "relay:mac",
        sessionId = "s-123",
        title = "改标题",
        expiresAt = 2_000L,
        revision = 4L,
    )

    private fun payload(
        runRef: String? = "r-1",
        revision: String? = "5",
        expiresAt: String? = "1999",
        state: String? = "done",
        sinceMs: String? = null,
        alert: String? = "1",
    ) = mapOf<String, String?>(
        "v" to "1",
        "hostDeviceId" to "d-9",
        "runRef" to runRef,
        "revision" to revision,
        "state" to state,
        "source" to "dsh",
        "occurredAt" to "1_500",
        "sinceMs" to sinceMs,
        "expiresAt" to expiresAt,
        "alert" to alert,
    )

    @Test fun acceptsANewerStateWithTheMapping() {
        val verdict = FcmPushDecision.decide(payload(), stored, "acc-1", now = 1_000L)
        assertTrue(verdict is FcmPushDecision.Verdict.Accept)
        verdict as FcmPushDecision.Verdict.Accept
        assertEquals(FcmPushDecision.State.Done, verdict.state)
        assertEquals("relay:mac", verdict.host)
        assertEquals("s-123", verdict.sessionId)
        assertEquals("改标题", verdict.title)
        assertTrue(verdict.alert)
    }

    @Test fun alertZeroIsSilentCardRefresh() {
        val verdict = FcmPushDecision.decide(payload(alert = "0"), stored, "acc-1", now = 1_000L)
        verdict as FcmPushDecision.Verdict.Accept
        assertFalse(verdict.alert)
    }

    @Test fun anOlderRevisionIsStaleAnEqualOneIsNot() {
        // Equal to the stored revision: the Host bumps the revision per ROUND,
        // not per state change — trackFocus stored running at N, the Server's
        // approval push is waiting_approval at the SAME N. That is the same
        // round, not a stale one: it must be accepted.
        val running = FcmPushDecision.Stored(
            account = "acc-1", host = "relay:mac", sessionId = "s-123", title = "t",
            expiresAt = 2_000L, revision = 4L, state = "running",
        )
        FcmPushDecision.decide(payload(revision = "4", state = "waiting_approval"), running, "acc-1", now = 1_000L)
            .let { assertTrue(it is FcmPushDecision.Verdict.Accept) }
        // Older.
        FcmPushDecision.decide(payload(revision = "3"), stored, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Stale; assertEquals(3L, it.payloadRevision); assertEquals(4L, it.storedRevision) }
    }

    @Test fun equalRevisionMayOnlyAdvanceWithinARound() {
        // Same revision N, a lower-ranked state than what is stored (done, rank 2):
        // a redelivered or out-of-order running/waiting must not repaint a terminal
        // card — it is treated as stale, not accepted.
        FcmPushDecision.decide(payload(revision = "4", state = "running"), stored, "acc-1", now = 1_000L)
            .let { assertTrue("a lower state at the same revision must not advance", it is FcmPushDecision.Verdict.Stale) }
        // A higher-ranked state at the same revision (running → done) advances and alerts.
        val running = FcmPushDecision.Stored(
            account = "acc-1", host = "relay:mac", sessionId = "s-123", title = "t",
            expiresAt = 2_000L, revision = 4L, state = "running",
        )
        FcmPushDecision.decide(payload(revision = "4", state = "done", alert = "1"), running, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Accept; assertTrue(it.alert) }
    }

    @Test fun equalRevisionDuplicateSuppressesTheAlert() {
        // The same state pushed twice at the same revision (an FCM redelivery):
        // the second is not a new state, so it must not re-alert.
        FcmPushDecision.decide(payload(revision = "4", state = "done", alert = "1"), stored, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Accept; assertFalse("a duplicate done at the same revision must not re-alert", it.alert) }
    }

    @Test fun expiredIsDropped() {
        val verdict = FcmPushDecision.decide(payload(expiresAt = "900"), stored, "acc-1", now = 1_000L)
        verdict as FcmPushDecision.Verdict.Expired
        assertEquals("r-1", verdict.runRef)
        assertEquals(900L, verdict.expiresAt)
    }

    @Test fun aDifferentAccountIsRejected() {
        val verdict = FcmPushDecision.decide(payload(), stored, "acc-2", now = 1_000L)
        verdict as FcmPushDecision.Verdict.WrongAccount
        assertEquals("acc-1", verdict.storedAccount)
        assertEquals("acc-2", verdict.currentAccount)
    }

    @Test fun aNeverTrackedRunRefIsDropped() {
        val verdict = FcmPushDecision.decide(payload(runRef = "unknown"), stored = null, account = "acc-1", now = 1_000L)
        assertEquals(FcmPushDecision.Verdict.UnknownRunRef("unknown"), verdict)
    }

    @Test fun missingOrBadFieldsAreMalformed() {
        FcmPushDecision.decide(payload(runRef = null), stored, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Malformed; assertTrue(it.reason.contains("runRef")) }
        FcmPushDecision.decide(payload(revision = "abc"), stored, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Malformed; assertTrue(it.reason.contains("revision")) }
        FcmPushDecision.decide(payload(expiresAt = null), stored, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Malformed; assertTrue(it.reason.contains("expiresAt")) }
        FcmPushDecision.decide(payload(state = "nonsense"), stored, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Malformed; assertTrue(it.reason.contains("nonsense")) }
    }

    @Test fun allSevenStatesParse() {
        assertEquals(FcmPushDecision.State.Running, FcmPushDecision.state("running"))
        assertEquals(FcmPushDecision.State.WaitingApproval, FcmPushDecision.state("waiting_approval"))
        assertEquals(FcmPushDecision.State.WaitingInput, FcmPushDecision.state("waiting_input"))
        assertEquals(FcmPushDecision.State.Done, FcmPushDecision.state("done"))
        assertEquals(FcmPushDecision.State.Failed, FcmPushDecision.state("failed"))
        // The computer-side stop and the result-unknown end must parse too — a
        // drop here would leave the card stuck on "running" after the person
        // hit stop (docs/design §4).
        assertEquals(FcmPushDecision.State.Stopped, FcmPushDecision.state("stopped"))
        assertEquals(FcmPushDecision.State.Ended, FcmPushDecision.state("ended"))
        assertEquals(FcmPushDecision.State.Unknown(""), FcmPushDecision.state(null))
    }

    @Test fun aMissingStateIsMalformedNotAFabricatedDone() {
        // A payload with no state must not slip into Accept and render as
        // "done" — that would turn an unknown round into a false completion.
        FcmPushDecision.decide(payload(state = null), stored, "acc-1", now = 1_000L)
            .let { it as FcmPushDecision.Verdict.Malformed; assertTrue(it.reason.contains("state")) }
    }

    @Test fun sinceMsSurvivesWhenPresent() {
        val verdict = FcmPushDecision.decide(payload(sinceMs = "1200"), stored, "acc-1", now = 1_000L)
        verdict as FcmPushDecision.Verdict.Accept
        assertEquals(1_200L, verdict.sinceMs)
    }
}
