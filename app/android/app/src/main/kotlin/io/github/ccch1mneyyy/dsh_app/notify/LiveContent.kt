package io.github.ccch1mneyyy.dsh_app.notify

/**
 * What the live activity says: one ongoing notification Android 16 promotes to a Live Update (the
 * status bar chip, the top of the shade, the lock screen), and that HyperOS, ColorOS and MagicOS
 * draw in their islands. Pure, so the JVM tests cover it.
 *
 * Three sources: phone control (native, [LiveActivity] builds it), the 7-state task card (Dart,
 * `lib/notify/task_card.dart`, from the real session signals) and the pet mood (Dart,
 * `lib/notify/live_activity.dart`). Phone control wins: DSH driving the phone is what the person
 * must be able to see and stop. The task card outranks the pet mood — it is the round's real
 * state, not the pet's reaction to it.
 */
data class LiveContent(
    val kind: Kind,
    val title: String,
    val text: String,
    /** The chip's words (`shortCriticalText`); null: the chip shows the run's clock. */
    val chip: String?,
    /** What the lock screen shows when it hides sensitive content. */
    val publicText: String,
    /** Wall-clock start: the chronometer counts from it; null: no clock. */
    val sinceMs: Long? = null,
    /** The pet pack whose picture goes with it; null: none chosen. */
    val packId: String? = null,
    /** The pet state (Clawd's names) the picture shows. */
    val mood: String = "idle",
    /** The conversation a tap opens; null opens the app. */
    val sessionId: String? = null,
    val host: String? = null,
    val eventId: String? = null,
    /** Phone control: the task its 停止操作 stops (never whichever is selected at tap time). */
    val phoneTaskId: Long? = null,
    /** The task card's display-only harness name (dsh / claude-code / codex). */
    val source: String? = null,
    /** The task card's round id (local turn number or remote runRef). */
    val turn: String? = null,
) {
    enum class Kind(val wire: String) {
        PHONE("phone"),
        WAITING("waiting"),
        RUNNING("running"),
        DONE("done"),
        FAILED("failed"),
        WAITING_APPROVAL("waitingApproval"),
        WAITING_INPUT("waitingInput"),
        STOPPED("stopped"),
        ENDED("ended");

        companion object {
            fun parse(wire: Any?): Kind? = values().firstOrNull { it.wire == wire }
        }
    }

    /** Still going: an indeterminate bar, refreshed while it lasts. */
    val busy: Boolean get() = kind == Kind.PHONE || kind == Kind.RUNNING

    /** A finish, shown for a long window: the card stays tappable until it expires. */
    val ending: Boolean get() =
        kind == Kind.DONE ||
            kind == Kind.FAILED ||
            kind == Kind.STOPPED ||
            kind == Kind.ENDED

    /** The status bar chip's words; null while a run counts up, so the chip shows its clock. */
    val chipWords: String? get() = if (kind == Kind.RUNNING && sinceMs != null) null else chip

    companion object {
        /** What Dart sends on either the `activity` (pet mood, 4-state `kind`) or the `taskCard`
         *  (real state, 7-state `state`) field; null for a missing or malformed one. `state`
         *  outranks `kind` when both are present. Phone is native's alone and is rejected here. */
        fun fromMap(m: Map<*, *>?): LiveContent? {
            m ?: return null
            // The 7-state task card arrives on `state` and outranks the legacy `kind`.
            (m["state"] as? String)?.let { state ->
                val parsed = Kind.parse(state) ?: return null
                if (parsed == Kind.PHONE) return null
                val title = (m["title"] as? String)?.takeIf { it.isNotBlank() } ?: return null
                fun str(key: String, max: Int) = (m[key] as? String)?.takeIf { it.isNotEmpty() }?.take(max)
                return LiveContent(
                    kind = parsed,
                    title = title.take(TITLE_MAX),
                    text = str("text", TEXT_MAX).orEmpty(),
                    chip = str("chip", CHIP_MAX),
                    publicText = str("publicText", TEXT_MAX) ?: title.take(TITLE_MAX),
                    sinceMs = (m["sinceMs"] as? Number)?.toLong()?.takeIf { it > 0 },
                    packId = str("packId", 64)?.takeIf { it != "none" },
                    mood = str("mood", 32) ?: "idle",
                    sessionId = str("sessionId", 200),
                    host = str("host", 400),
                    eventId = str("eventId", 200),
                    source = str("source", 32),
                    turn = str("turn", 64),
                )
            }
            // The legacy 4-state pet mood arrives on `kind`.
            val kind = Kind.parse(m["kind"])?.takeIf { it != Kind.PHONE } ?: return null
            val title = (m["title"] as? String)?.takeIf { it.isNotBlank() } ?: return null
            fun str(key: String, max: Int) = (m[key] as? String)?.takeIf { it.isNotEmpty() }?.take(max)
            return LiveContent(
                kind = kind,
                title = title.take(TITLE_MAX),
                text = str("text", TEXT_MAX).orEmpty(),
                chip = str("chip", CHIP_MAX),
                publicText = str("publicText", TEXT_MAX) ?: title.take(TITLE_MAX),
                sinceMs = (m["sinceMs"] as? Number)?.toLong()?.takeIf { it > 0 },
                packId = str("packId", 64)?.takeIf { it != "none" },
                mood = str("mood", 32) ?: "idle",
                sessionId = str("sessionId", 200),
                host = str("host", 400),
                eventId = str("eventId", 200),
            )
        }

        /** Phone control first, then the task card, then the pet mood. */
        fun pick(taskCard: LiveContent?, agent: LiveContent?, phone: LiveContent?): LiveContent? =
            phone ?: taskCard ?: agent

        const val TITLE_MAX = 80
        const val TEXT_MAX = 160
        /** Android shows a chip's text whole up to about seven characters. */
        const val CHIP_MAX = 12
    }
}
