package io.github.ccch1mneyyy.dsh_app.notify

/**
 * The offline push verdict, decided without touching the notification system:
 * given the Data payload the Server sent, the runRef↔mapping this device
 * persisted while connected, the account signed in now, and the wall clock,
 * what to do with it. Pure, so a unit test drives every branch with a fake
 * clock and prefs (FcmPushServiceTest).
 *
 * The payload carries only declassified control fields (docs/design §4.4):
 * `v`, `hostDeviceId`, `runRef`, `revision`, `state`, `source`, `occurredAt`,
 * `sinceMs`, `expiresAt`, `alert`. Never a sessionId or title — those come
 * from the local [FcmRunRefStore] mapping, which is why a push for a runRef
 * this device never tracked is dropped, not guessed.
 */
object FcmPushDecision {

    /** What the payload's `state` field says: the seven task-card states.
     *  A push can carry any of them, including the computer-side `stopped`
     *  and a result-unknown `ended` — those must render, not be dropped. */
    sealed interface State {
        data object Running : State
        data object WaitingApproval : State
        data object WaitingInput : State
        data object Done : State
        data object Failed : State
        data object Stopped : State
        data object Ended : State
        data class Unknown(val raw: String) : State
    }

    /** The one-way progression within a single round (the Host bumps the
     *  revision per round, so one revision N flows running → waiting →
     *  terminal). Higher ranks only advance over lower ones; a lower or
     *  equal rank is a redelivery, never an overwrite. */
    fun stateRank(state: State): Int = when (state) {
        is State.Running -> 0
        is State.WaitingApproval, is State.WaitingInput -> 1
        is State.Done, is State.Failed, is State.Stopped, is State.Ended -> 2
        is State.Unknown -> -1
    }

    fun state(raw: String?): State = when (raw) {
        "running" -> State.Running
        "waiting_approval" -> State.WaitingApproval
        "waiting_input" -> State.WaitingInput
        "done" -> State.Done
        "failed" -> State.Failed
        "stopped" -> State.Stopped
        "ended" -> State.Ended
        null -> State.Unknown("")
        else -> State.Unknown(raw)
    }

    sealed interface Verdict {
        /** Apply: rebuild the card from the stored mapping. */
        data class Accept(
            val state: State,
            val account: String,
            val host: String,
            val sessionId: String,
            val title: String,
            val sinceMs: Long?,
            val alert: Boolean,
        ) : Verdict

        /** A lower-or-equal revision for the same runRef: an older state redelivered. */
        data class Stale(val runRef: String, val payloadRevision: Long, val storedRevision: Long) : Verdict

        /** expiresAt is in the past: the round is no longer live. */
        data class Expired(val runRef: String, val expiresAt: Long, val now: Long) : Verdict

        /** The runRef was tracked for a different account: this login must not show it. */
        data class WrongAccount(val runRef: String, val storedAccount: String, val currentAccount: String) : Verdict

        /** No mapping for the runRef: never tracked here (or cleared on logout). */
        data class UnknownRunRef(val runRef: String) : Verdict

        /** The payload is malformed: a required field missing or the wrong type. */
        data class Malformed(val reason: String) : Verdict
    }

    data class Stored(
        val account: String,
        val host: String,
        val sessionId: String,
        val title: String,
        val expiresAt: Long,
        val revision: Long,
        val state: String = "done",
        val sinceMs: Long? = null,
        /** Wall-clock when this mapping was last written; used to pick the
         *  most recently tracked card across sessions (revision is not
         *  comparable across runRefs). */
        val updatedAt: Long = 0L,
    )

    /**
     * @param payload the Data map exactly as [FcmPushService] receives it.
     * @param stored  the runRef's persisted mapping (null: never tracked).
     * @param account the account signed in now ("" when none).
     * @param now     the wall clock, millis.
     */
    fun decide(payload: Map<String, String?>, stored: Stored?, account: String, now: Long): Verdict {
        val runRef = payload["runRef"]
        if (runRef.isNullOrEmpty()) return Verdict.Malformed("missing runRef")
        val revisionRaw = payload["revision"]
        val revision = revisionRaw?.toLongOrNull()
        if (revision == null) return Verdict.Malformed("revision not a number: $revisionRaw")
        val expiresAtRaw = payload["expiresAt"]
        val expiresAt = expiresAtRaw?.toLongOrNull()
        if (expiresAt == null) return Verdict.Malformed("expiresAt not a number: $expiresAtRaw")
        val state = state(payload["state"])
        // Both a missing state ("" here) and an unrecognized one are malformed:
        // a push must carry exactly one of the seven task-card states. Never
        // default a blank to "done" — that would fabricate a finished card.
        if (state is State.Unknown) return Verdict.Malformed("missing or unknown state '${state.raw}'")
        if (stored == null) return Verdict.UnknownRunRef(runRef)
        // account isolation: a push tracked under another login must not surface here.
        if (stored.account != account) return Verdict.WrongAccount(runRef, stored.account, account)
        if (now >= expiresAt) return Verdict.Expired(runRef, expiresAt, now)
        // monotonicity: a push STRICTLY older than what is stored is stale.
        // An equal revision is not stale: the online trackFocus write and the
        // offline push describe the SAME round — trackFocus records the round
        // while connected (running, revision N), then the Server pushes the
        // approval of that same round (waiting_approval, revision N). Treating
        // the equal revision as stale drops the approval push forever. But
        // within the SAME revision the state may only advance forward: the
        // Host bumps the revision per round, so running → waiting_approval →
        // done are one round at revision N. A redelivered or out-of-order
        // lower state (done back to running) must not repaint a terminal card,
        // and an exact duplicate (same state twice) must not re-alert.
        if (revision < stored.revision) return Verdict.Stale(runRef, revision, stored.revision)
        val sinceMs = payload["sinceMs"]?.toLongOrNull()
        var alert = payload["alert"] == "1"
        if (revision == stored.revision) {
            val rank = stateRank(state)
            val storedRank = stateRank(state(stored.state))
            if (rank < storedRank) return Verdict.Stale(runRef, revision, stored.revision)
            if (rank == storedRank) alert = false // duplicate delivery of the same state
        }
        return Verdict.Accept(
            state = state,
            account = account,
            host = stored.host,
            sessionId = stored.sessionId,
            title = stored.title,
            sinceMs = sinceMs,
            alert = alert,
        )
    }
}
