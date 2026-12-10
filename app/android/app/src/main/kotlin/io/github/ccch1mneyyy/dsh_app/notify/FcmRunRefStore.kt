package io.github.ccch1mneyyy.dsh_app.notify

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * The runRef → conversation mapping a connected round records while it tracks
 * [FcmPushDecision.Stored], so an offline push can rebuild the card without the
 * Server ever sending a sessionId or title (docs/design §4.4). One entry per
 * runRef; the account is stored so a later sign-in to a different account
 * cannot surface the previous one's cards. A logout clears the whole account's
 * mappings.
 *
 * Persisted to `dsh_live` (the same prefs file the live activity keeps) under
 * a single JSON key, so no extra file to clean up. [FcmRunRefStoreTest] drives
 * it with a fake SharedPreferences, no Android types.
 */
class FcmRunRefStore(context: Context) {
    private val prefs: SharedPreferences = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    companion object {
        private const val PREFS = "dsh_live"
        private const val K_RUN_REFS = "fcm_run_refs"
        private const val K_ACCOUNT = "fcm_account"
    }

    /** The relay account signed in now ("" when none); Dart keeps it current. */
    fun account(): String = prefs.getString(K_ACCOUNT, "").orEmpty()

    fun setAccount(account: String) {
        prefs.edit().putString(K_ACCOUNT, account).apply()
    }

    /** Read every stored mapping back, keyed by runRef. */
    fun all(): Map<String, FcmPushDecision.Stored> {
        val raw = prefs.getString(K_RUN_REFS, null) ?: return emptyMap()
        val out = LinkedHashMap<String, FcmPushDecision.Stored>()
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val runRef = o.optString("runRef").takeIf { it.isNotEmpty() } ?: continue
                out[runRef] = FcmPushDecision.Stored(
                    account = o.optString("account"),
                    host = o.optString("host"),
                    sessionId = o.optString("sessionId"),
                    title = o.optString("title"),
                    expiresAt = o.optLong("expiresAt"),
                    revision = o.optLong("revision"),
                    state = o.optString("state"),
                    sinceMs = if (o.isNull("sinceMs")) null else o.optLong("sinceMs"),
                    updatedAt = o.optLong("updatedAt"),
                )
            }
        }
        return out
    }

    fun stored(runRef: String): FcmPushDecision.Stored? = all()[runRef]

    /**
     * Record or advance the mapping for [runRef]. [revision] must be the
     * round's own revision; a revision STRICTLY older than the stored one is
     * dropped whole — it never lowers the high-water mark nor overwrites the
     * newer state with a stale one. An equal revision advances the state:
     * the Host bumps the revision per round, not per state change, so one
     * round flows running → waiting_approval → done all at revision N, and
     * only accepting the equal revision lets the card's state follow the
     * round. Returns the value now stored.
     */
    fun put(
        runRef: String,
        account: String,
        host: String,
        sessionId: String,
        title: String,
        expiresAt: Long,
        revision: Long,
        state: String = "done",
        sinceMs: Long? = null,
        now: Long = System.currentTimeMillis(),
    ): FcmPushDecision.Stored {
        val current = all().toMutableMap()
        val existing = current[runRef]
        if (existing != null && revision < existing.revision) return existing
        // Same revision, lower state rank: a redelivered `running` (or a late
        // online trackFocus put) must not repaint a terminal card, mirroring
        // the monotonic rule FcmPushDecision.decide enforces on the push side.
        if (existing != null && revision == existing.revision &&
            FcmPushDecision.stateRank(FcmPushDecision.state(state)) <
            FcmPushDecision.stateRank(FcmPushDecision.state(existing.state))
        ) return existing
        // Strictly increasing write time, even for two puts in the same
        // millisecond: latestLiveCard picks the max, and a tie would let the
        // older record win. Monotonicity also survives a clock step back.
        val lastMax = current.values.maxOfOrNull { it.updatedAt } ?: 0L
        val value = FcmPushDecision.Stored(
            account = account,
            host = host,
            sessionId = sessionId,
            title = title,
            expiresAt = expiresAt,
            revision = revision,
            state = state,
            sinceMs = sinceMs,
            updatedAt = maxOf(now, lastMax + 1),
        )
        current[runRef] = value
        write(current)
        return value
    }

    /** Drop one mapping (its round is over or the user untracked it). */
    fun remove(runRef: String) {
        val current = all().toMutableMap()
        if (current.remove(runRef) != null) write(current)
    }

    /**
     * Drop every mapping for this (host, sessionId) pair, terminal or not,
     * leaving other sessions/hosts untouched. Called on a foreground reconnect
     * that confirms no active round (TURN_NOT_ACTIVE): the card's job is done,
     * the user is in the app and can see the session. The 1-hour terminal
     * window is still enforced by [expiresAt] in [latestLiveCard] for the
     * background case (a push updates the card to terminal while the app is
     * closed; the user opens it later and the card is still tappable).
     */
    fun clearSession(host: String, sessionId: String) {
        val current = all().toMutableMap()
        val gone = current.entries
            .filter { it.value.host == host && it.value.sessionId == sessionId }
            .map { it.key }
        if (gone.isEmpty()) return
        gone.forEach { current.remove(it) }
        write(current)
    }

    /**
     * True while this device holds a not-yet-expired offline card for the
     * signed-in account. [LiveActivity] consults this before canceling the
     * 3083 post on a cold start, so the first empty frame from Dart (or the
     * engine's restart) doesn't wipe a card a killed process left — the card
     * stays until Dart reconnect-corrects it or it expires.
     */
    fun hasLiveOfflineCard(now: Long): Boolean {
        return latestLiveCard(now) != null
    }

    /**
     * The newest not-yet-expired offline card for the signed-in account, as a
     * [LiveContent]-shaped map (the 7-state task card fields), or null. This is
     * what [LiveActivity] rebuilds the 3083 post from when it would otherwise
     * cancel on an empty first frame — the cold-start anti-wipe.
     *
     * The store keeps `state` in the data wire (snake_case `waiting_approval`),
     * but `fromMap`→`Kind.parse` matches the render wire (`waitingApproval`).
     * This is the single conversion point, so both the online track write and
     * the offline push write leave the store in one form and only the read
     * boundary translates. The `title` is raw data here; the renderer
     * ([LiveActivity]) decides the lock-screen `publicText` and the chip words,
     * so a conversation title never leaks onto the lock screen.
     */
    fun latestLiveCard(now: Long): Map<String, Any?>? {
        val account = account()
        if (account.isEmpty()) return null
        // Pick the most-recently-tracked card by write time, not revision:
        // revision is the Host's per-round counter, independent across
        // runRefs, so comparing it across sessions is meaningless.
        val best = all().values
            .filter { it.account == account && it.expiresAt > now }
            .maxByOrNull { it.updatedAt }
            ?: return null
        return mapOf(
            "state" to renderWire(best.state),
            "title" to best.title,
            "text" to "",
            "chip" to null,
            "publicText" to best.title,
            "sinceMs" to best.sinceMs,
            "sessionId" to best.sessionId,
            "host" to best.host,
            "turn" to null,
            "source" to null,
        )
    }

    /** The data wire (snake_case) to the render wire `Kind.parse` expects. */
    private fun renderWire(state: String): String = when (state) {
        "waiting_approval" -> "waitingApproval"
        "waiting_input" -> "waitingInput"
        else -> state
    }

    /** Clear every mapping recorded under [account] (a sign-out). */
    fun clearAccount(account: String) {
        val current = all().toMutableMap()
        val gone = current.keys.filter { current[it]!!.account == account }
        if (gone.isEmpty()) return
        gone.forEach { current.remove(it) }
        write(current)
    }

    private fun write(mappings: Map<String, FcmPushDecision.Stored>) {
        val arr = JSONArray()
        for ((runRef, s) in mappings) {
            arr.put(
                JSONObject()
                    .put("runRef", runRef)
                    .put("account", s.account)
                    .put("host", s.host)
                    .put("sessionId", s.sessionId)
                    .put("title", s.title)
                    .put("expiresAt", s.expiresAt)
                    .put("revision", s.revision)
                    .put("state", s.state)
                    .put("sinceMs", s.sinceMs ?: JSONObject.NULL)
                    .put("updatedAt", s.updatedAt),
            )
        }
        prefs.edit().putString(K_RUN_REFS, arr.toString()).apply()
    }
}
