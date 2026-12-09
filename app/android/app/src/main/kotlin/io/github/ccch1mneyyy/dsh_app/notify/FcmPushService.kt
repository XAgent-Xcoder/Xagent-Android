package io.github.ccch1mneyyy.dsh_app.notify

import android.app.ActivityManager
import android.content.Context
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.R

/**
 * The offline push receiver: when the Server's FCM data message lands while
 * Flutter is not running (process recycled, or a deep background the OS froze),
 * this rebuilds the task card from the runRef→mapping [FcmRunRefStore] recorded
 * while connected, and raises a heads-up if the payload's `alert` is "1".
 *
 * The payload carries only declassified control fields (docs/design §4.4) —
 * never a sessionId or title. Those come from the local store; a push for a
 * runRef this device never tracked is dropped, not guessed. The decision itself
 * is [FcmPushDecision], and the decision + store write together are [handle],
 * both unit-tested without any Android notification runtime.
 *
 * This runs as a plain [FirebaseMessagingService]; it does NOT start the app
 * (no headless Dart engine) and does NOT start [LiveTaskService] — there is no
 * long-lived connection to protect while Flutter is down, and a 60-minute wake
 * lock would be pure drain. The card is rebuilt by [LiveActivity]'s offline
 * branch (via [handle]'s store write + [LiveActivity.refresh]), which posts the
 * 3083 notification and returns before its keep-alive line.
 */
class FcmPushService : FirebaseMessagingService() {

    /** A token rotation: forward it to the plugin's EventChannel so Dart
     *  re-registers with the Server under the new token. */
    override fun onNewToken(token: String) {
        NotifyPlugin.dispatchFcmToken(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val ctx = applicationContext
        val payload = message.data
        if (payload.isEmpty()) return
        val store = FcmRunRefStore(ctx)
        val verdict = handle(ctx, payload, store, store.account(), System.currentTimeMillis())
        if (verdict is FcmPushDecision.Verdict.Accept) {
            // Rebuild the 3083 card (no keep-alive service, see the class doc).
            // Clear any stale in-memory taskCard for this session so apply()
            // picks up the newer state we just persisted to FcmRunRefStore.
            LiveActivity.onOfflinePush(ctx, verdict.host, verdict.sessionId)
            // Foreground (iOS N4 / Android equivalent): the app is showing the
            // session, its UI already renders the alert inline; a loud heads-up
            // would be a double notification. Suppress it when the app is
            // foreground; the card still updates silently.
            if (verdict.alert && !isAppForeground(ctx)) alertHeadsUp(ctx, verdict)
        }
    }

    /**
     * Decide what a push does and record its state. Pure enough for a JVM test
     * (no [LiveActivity], no notification channels). [now] is the wall clock in
     * epoch millis, matching the payload's `expiresAt`. Returns the verdict.
     */
    internal fun handle(
        ctx: Context,
        payload: Map<String, String?>,
        store: FcmRunRefStore,
        account: String,
        now: Long,
    ): FcmPushDecision.Verdict {
        val runRef = payload["runRef"]
        if (runRef.isNullOrEmpty()) return FcmPushDecision.Verdict.Malformed("missing runRef")
        val verdict = FcmPushDecision.decide(payload, store.stored(runRef), account, now)
        if (verdict is FcmPushDecision.Verdict.Accept) {
            store.put(
                runRef = runRef,
                account = account,
                host = verdict.host,
                sessionId = verdict.sessionId,
                title = verdict.title,
                expiresAt = payload["expiresAt"]?.toLongOrNull() ?: 0L,
                revision = payload["revision"]?.toLongOrNull() ?: 0L,
                state = stateName(verdict.state),
                sinceMs = verdict.sinceMs,
            )
        }
        return verdict
    }

    /**
     * A `waiting_approval` / `waiting_input` / `done` / `failed` state the Server
     * marks `alert:"1"` gets a heads-up on the loud channel, not just the silent
     * 3083 card update — that is the "the round needs you, or it finished" signal.
     * The card itself is the live activity; this is its sound.
     */
    /** True while the app process is foreground or visible — used to suppress
     *  the heads-up banner when the user is already watching the session. */
    internal fun isAppForeground(ctx: Context): Boolean {
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        for (p in am.runningAppProcesses) {
            if (p.processName == ctx.packageName) {
                return p.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND ||
                       p.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE
            }
        }
        return false
    }

    private fun alertHeadsUp(ctx: Context, v: FcmPushDecision.Verdict.Accept) {
        ChatNotifier(ctx).show(
            ChatNotifier.Post(
                group = v.host + "|" + v.sessionId,
                key = "fcm-" + stateName(v.state),
                attention = v.state is FcmPushDecision.State.WaitingApproval || v.state is FcmPushDecision.State.WaitingInput,
                title = v.title,
                // The unlocked body line: the round's state, worded exactly like
                // the live card (taskChip running/waiting/done/failed/stopped/ended).
                text = chipText(ctx, v.state),
                publicText = AppStrings.get(ctx, R.string.notify_new_reminder),
                sessionId = v.sessionId,
                host = v.host,
                kind = "live",
                eventId = null,
            ),
        )
    }

    /** The heads-up's body word for a state — the same wording the live task
     *  card uses, so a pushed approval reads identically to an online one. */
    private fun chipText(ctx: Context, state: FcmPushDecision.State): String = when (state) {
        is FcmPushDecision.State.Running -> AppStrings.get(ctx, R.string.task_chip_running)
        is FcmPushDecision.State.WaitingApproval -> AppStrings.get(ctx, R.string.task_chip_waiting_approval)
        is FcmPushDecision.State.WaitingInput -> AppStrings.get(ctx, R.string.task_chip_waiting_input)
        is FcmPushDecision.State.Done -> AppStrings.get(ctx, R.string.task_chip_done)
        is FcmPushDecision.State.Failed -> AppStrings.get(ctx, R.string.task_chip_failed)
        is FcmPushDecision.State.Stopped -> AppStrings.get(ctx, R.string.task_chip_stopped)
        is FcmPushDecision.State.Ended -> AppStrings.get(ctx, R.string.task_chip_ended)
        is FcmPushDecision.State.Unknown -> AppStrings.get(ctx, R.string.task_chip_ended)
    }

    /**
     * The stored task-card state, in the data wire the Host and FCM payload
     * use (snake_case). Both the online [trackFocus] write and this offline
     * push write the store in this same form, so [FcmRunRefStore.latestLiveCard]
     * is the single point that converts to the render wire (Kind.parse's
     * camelCase waitingApproval / waitingInput) before posting. The store's
     * `state` never sees two different forms, no matter which path wrote it.
     */
    internal fun stateName(state: FcmPushDecision.State): String = when (state) {
        is FcmPushDecision.State.Running -> "running"
        is FcmPushDecision.State.WaitingApproval -> "waiting_approval"
        is FcmPushDecision.State.WaitingInput -> "waiting_input"
        is FcmPushDecision.State.Done -> "done"
        is FcmPushDecision.State.Failed -> "failed"
        is FcmPushDecision.State.Stopped -> "stopped"
        is FcmPushDecision.State.Ended -> "ended"
        // decide() rejects a missing or unknown state before it can be stored,
        // so this is a defensive fall-through, not a fabricated result.
        is FcmPushDecision.State.Unknown -> "ended"
    }
}
