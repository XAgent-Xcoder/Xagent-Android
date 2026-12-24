package io.github.ccch1mneyyy.dsh_app.notify

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.provider.Settings
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.pet.PetOverlay
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl
import io.github.ccch1mneyyy.dsh_app.runtime.DshService
import io.github.ccch1mneyyy.dsh_app.theme.ThemeAccent

/**
 * The live activity: one ongoing notification (channel [CHANNEL], id [ID]) while DSH works, waits
 * on the person or drives the phone, asking Android 16 to promote it to a Live Update: the status
 * bar chip, the top of the shade, the lock screen. HyperOS 3.1+, ColorOS 16 and MagicOS 10 draw
 * promoted notifications in their islands; HyperOS's focus template rides along where SystemUI
 * takes it ([XiaomiFocus]). vivo's 原子岛 and Samsung's Now Bar take allowlisted apps only (on
 * OriginOS 6 the extras are stripped from anyone else's notification), so nothing here aims at them.
 *
 * Posted only where it is more than one more ongoing notification: promotion allowed for this app
 * (`canPostPromotedNotifications`, Android 16 QPR1+), or HyperOS taking the focus template.
 * Elsewhere — OriginOS 6's QPR0 framework compiles promotion out — nothing is posted.
 *
 * Promotion checks the notification and the `POST_PROMOTED_NOTIFICATIONS` permission, not the
 * target SDK, so targetSdk 28 is no obstacle; [EXTRA_REQUEST_PROMOTED_ONGOING] is spelled out
 * because it is public only from SDK 36.1. Updates run on one background thread, at most one post
 * per [MIN_GAP_MS] (NotificationManager drops bursts); the post is refreshed while it lasts and
 * times out otherwise, so a process that died doesn't leave 「工作中」 behind.
 *
 * Content: [LiveContent]. The agent's part comes from Dart ([update]); phone control's is read
 * here ([PhoneControl.liveTask]) whenever it changes ([refresh]).
 */
object LiveActivity {
    const val CHANNEL = "dsh-live"
    const val ID = 3083

    /** `Notification.EXTRA_REQUEST_PROMOTED_ONGOING` (SDK 36.1). */
    const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"

    private const val PREFS = "dsh_live"
    private const val K_ENABLED = "enabled"
    private const val MIN_GAP_MS = 600L
    private const val REFRESH_MS = 4 * 60_000L
    /** While a round is still going: re-post, self-time-out if nothing updates. */
    internal const val TIMEOUT_MS = 10 * 60_000L
    /** A finished card stays tappable for an hour (spec §3, aligned with iOS). */
    internal const val ENDING_TIMEOUT_MS = 3_600_000L
    /** Stop refreshing a non-terminal card after an hour with no new content update,
     *  so a frozen Dart side or lost signal cannot keep a stale running card alive forever. */
    internal const val MAX_STALE_REPOST_MS = ENDING_TIMEOUT_MS
    private const val PORTRAIT_DP = 64

    private val handler: Handler by lazy { Handler(HandlerThread("dsh-live").apply { start() }.looper) }

    @Volatile private var app: Context? = null
    @Volatile private var taskCard: LiveContent? = null
    @Volatile private var agent: LiveContent? = null
    @Volatile private var packId: String? = null
    /** 1.1 (docs/design 2026-12-09 收口 task): true once Dart has actively sent a
     *  non-null taskCard/agent frame in this process. Until then a null frame is a
     *  cold-start "first empty frame" and `apply()` may rebuild from FcmRunRefStore
     *  (the anti-wipe). After it, a null frame is an explicit Dart dismiss: cancel
     *  the post directly instead of resurrecting a stale store entry. [onOfflinePush]
     *  resets it to false — an offline FCM push takes the card back from the store,
     *  so the rebuild must be allowed again. */
    @Volatile private var validFrameSeen = false

    // Live thread only.
    private var shown: LiveContent? = null
    /** The last card posted, so [LiveTaskService] can bind it to startForeground (一卡两用). */
    @Volatile var lastNotification: Notification? = null
    /** Unknown at start: a post of an earlier process may still be up. */
    private var posted = true
    private var postedAt = 0L
    private var lastRealUpdateAt = 0L
    private var phoneTask = 0L
    private var phoneSince = 0L
    private var portraitKey: String? = null
    private var portrait: Bitmap? = null

    private val applyNow = Runnable { apply(isRepost = false) }
    private val repost = Runnable {
        if (shouldStopStaleRepost(SystemClock.elapsedRealtime(), lastRealUpdateAt)) {
            app?.let { LiveTaskService.setActive(it, false) }
            return@Runnable
        }
        shown = null
        apply(isRepost = true)
    }

    internal fun shouldStopStaleRepost(nowElapsedMs: Long, lastUpdateElapsedMs: Long): Boolean =
        lastUpdateElapsedMs > 0L && nowElapsedMs - lastUpdateElapsedMs >= MAX_STALE_REPOST_MS

    /**
     * Dart's part: whether the live activity is on ([enabled], kept for phone control while no
     * engine runs), the pet pack the pictures come from, the 7-state task card ([taskCard]; the
     * round's real state, preferred over the pet's mood [agent]) — one of them may be null.
     */
    fun update(context: Context, enabled: Boolean, packId: String?, taskCard: LiveContent?, agent: LiveContent?) {
        val ctx = attach(context)
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean(K_ENABLED, true) != enabled) prefs.edit().putBoolean(K_ENABLED, enabled).apply()
        this.packId = packId?.takeIf { it.isNotEmpty() && it != "none" }
        this.taskCard = taskCard
        this.agent = agent
        refresh(ctx)
    }

    /**
     * A brought pet's files changed (imported again, removed): its cached portrait is stale though
     * its id isn't. Drawn again from the files, and a post showing it is redone. Any thread.
     */
    fun forgetPack(context: Context, pack: String) {
        val ctx = attach(context)
        handler.post {
            if (portraitKey?.startsWith("$pack/") != true) return@post
            portraitKey = null
            portrait = null
            // The post carries the old picture; the same content would not be posted again.
            shown = null
            refresh(ctx)
        }
    }

    /**
     * An offline FCM push updated [FcmRunRefStore] with a newer state for
     * ([host], [sessionId]). While the process is still alive in background,
     * the in-memory [taskCard] still holds the pre-background state (e.g.
     * `running`), which would mask the store in [apply] and leave the island
     * stuck. Drop the stale in-memory card for that session (and reset [shown]
     * so the rebuilt card always posts) before refreshing.
     */
    fun onOfflinePush(context: Context, host: String, sessionId: String) {
        val ctx = attach(context)
        handler.post {
            // Clear any pre-background in-memory taskCard (same session or
            // another session that was showing before backgrounding) so apply()
            // rebuilds from FcmRunRefStore.latestLiveCard() with the state this
            // push just persisted.
            taskCard = null
            // The card is back in FcmRunRefStore; the rebuild branch in apply()
            // must be allowed to fire again.
            validFrameSeen = false
            shown = null
            refresh(ctx)
        }
    }

    /** Something it shows changed: post the latest within [MIN_GAP_MS] of the last post. Any thread. */
    fun refresh(context: Context) {
        attach(context)
        handler.removeCallbacks(applyNow)
        val wait = (postedAt + MIN_GAP_MS - SystemClock.elapsedRealtime()).coerceAtLeast(0)
        handler.postDelayed(applyNow, wait)
    }

    /**
     * What the person's phone offers: `supported` (promotion exists here, or HyperOS takes the
     * focus template), `allowed` (and it is on for this app), `settings` (the system page to turn
     * it on opens). A binder call into SystemUI on HyperOS: call off the main thread.
     */
    fun status(context: Context): Map<String, Any?> {
        val ctx = attach(context)
        val canPost = canPromote(ctx)
        val page = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA &&
            settingsIntent(ctx).resolveActivity(ctx.packageManager) != null
        val xiaomi = XiaomiFocus.allowed(ctx)
        return mapOf(
            "supported" to (canPost || page || xiaomi),
            "allowed" to (canPost || xiaomi),
            "settings" to page,
            "xiaomiFocus" to xiaomi,
            "sdk" to Build.VERSION.SDK_INT,
        )
    }

    /** The system page with this app's 「实时活动」 switch (Android 16 QPR1+); check it resolves. */
    @SuppressLint("InlinedApi")
    fun settingsIntent(context: Context): Intent =
        Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)

    private fun attach(context: Context): Context = context.applicationContext.also { app = it }

    private fun enabled(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(K_ENABLED, true)

    private fun canPromote(ctx: Context): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA &&
        runCatching { nm(ctx).canPostPromotedNotifications() }.getOrDefault(false)

    private fun nm(ctx: Context) = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    /** The one status-bar icon shared by the main card and its lock-screen [publicVersion]:
     *  the brand X. ColorOS's island draws this icon whatever the card, so a phone-control
     *  card must not carry the upstream DSH glyph. Spelled as a function, not a `const`:
     *  a constant lets the release build's resource shrinker drop the drawable. */
    private fun smallIcon(): Int = R.drawable.xagent_mono

    /** The offline task card's chip word for its render-wire `state`
     *  (`waitingApproval` / `waitingInput` are the camelCase Kind.parse matches).
     *  A null or unrecognized state shows no chip word — the compact island then
     *  falls back to the clock, never to a fabricated word. */
    private fun chipWord(ctx: Context, state: String?): String? = when (state) {
        "running" -> AppStrings.get(ctx, R.string.task_chip_running)
        "waitingApproval" -> AppStrings.get(ctx, R.string.task_chip_waiting_approval)
        "waitingInput" -> AppStrings.get(ctx, R.string.task_chip_waiting_input)
        "done" -> AppStrings.get(ctx, R.string.task_chip_done)
        "failed" -> AppStrings.get(ctx, R.string.task_chip_failed)
        "stopped" -> AppStrings.get(ctx, R.string.task_chip_stopped)
        "ended" -> AppStrings.get(ctx, R.string.task_chip_ended)
        else -> null
    }

    private fun apply(isRepost: Boolean = false) {
        val ctx = app ?: return
        val promotable = enabled(ctx) && (canPromote(ctx) || XiaomiFocus.allowed(ctx))
        val content = if (enabled(ctx)) {
            LiveContent.pick(taskCard, agent, phoneContent(ctx))
        } else {
            null
        }
        if (content != null) {
            // A real card: from this moment on the store no longer owns the
            // 3083 slot — a null frame is a dismissal (1.1).
            validFrameSeen = true
        }
        if (content == null) {
            // 1.1 (docs/design 2026-12-09 收口 task): only rebuild from the store
            // while validFrameSeen is false — i.e. Dart has not yet sent a real
            // card in this process (cold-start "first empty frame"). Once Dart has
            // actively driven the card (validFrameSeen == true), a null frame is an
            // explicit dismissal and must cancel the post directly; otherwise the
            // rebuild branch would resurrect a stale store entry the user just
            // cleared by viewing the session.
            if (!validFrameSeen) {
                // Cold-start anti-wipe (docs/design §4, paths 1-3): a new process or Dart's
                // first empty frame would cancel the 3083 card, but a killed process may have
                // left a still-valid offline card in FcmRunRefStore. Rebuild it instead, and
                // without the keep-alive service (no long-lived connection to protect while
                // Flutter is down). An expired or other-account card is not returned, so a
                // genuinely finished card still gets cancelled here. Respects the toggle: a
                // user who turned the live activity off gets no rebuilt card, only the
                // separate alert-channel heads-up.
                val offline = if (enabled(ctx)) {
                    runCatching { FcmRunRefStore(ctx).latestLiveCard(System.currentTimeMillis()) }.getOrNull()
                } else {
                    null
                }
                if (offline != null) {
                    // The store hands back the raw mapping (render-wire `state`, the
                    // real `title`). The lock screen must not leak that title, and
                    // the compact island needs its state word — so this rebuild site,
                    // which alone has the localized strings, injects the generic
                    // publicText and the chip before fromMap. The store stays pure.
                    val card = offline.toMutableMap()
                    card["publicText"] = AppStrings.get(ctx, R.string.task_public)
                    card["chip"] = chipWord(ctx, offline["state"] as? String)
                    val rebuilt = LiveContent.fromMap(card)
                    if (rebuilt != null) {
                        runCatching { post(ctx, rebuilt, promotable) }.onFailure { return }
                        posted = true
                        shown = rebuilt
                        val nowElapsed = SystemClock.elapsedRealtime()
                        postedAt = nowElapsed
                        if (!isRepost) lastRealUpdateAt = nowElapsed
                        handler.removeCallbacks(repost)
                        if (!rebuilt.ending) handler.postDelayed(repost, REFRESH_MS)
                        return
                    }
                }
            }
            handler.removeCallbacks(repost)
            if (posted) nm(ctx).cancel(ID)
            posted = false
            shown = null
            lastNotification = null
            lastRealUpdateAt = 0L
            LiveTaskService.setActive(ctx, false)
            return
        }
        if (content == shown) return
        runCatching { post(ctx, content, promotable) }.onFailure { return }
        posted = true
        shown = content
        val nowElapsed = SystemClock.elapsedRealtime()
        postedAt = nowElapsed
        if (!isRepost) lastRealUpdateAt = nowElapsed
        handler.removeCallbacks(repost)
        if (!content.ending) handler.postDelayed(repost, REFRESH_MS)
        // 一卡两用: keep the process (and Dart's live connection) up while the card
        // is running, so the user can lock the screen or switch apps without the
        // card being frozen. Release the foreground service and its wake lock the
        // moment the card turns terminal — no extra notification is posted. The
        // offline rebuild branch above returns before this line, so the keep-alive
        // service never starts for a card Flutter itself isn't driving — no
        // connection to protect, and a 60-minute wake lock would be pure drain.
        LiveTaskService.setActive(ctx, !content.ending)
    }

    private fun phoneContent(ctx: Context): LiveContent? {
        val task = PhoneControl.peek()?.liveTask() ?: return null
        if (task.id != phoneTask) {
            phoneTask = task.id
            phoneSince = System.currentTimeMillis()
        }
        val title = AppStrings.get(ctx, R.string.phone_running)
        return LiveContent(
            kind = LiveContent.Kind.PHONE,
            title = title,
            text = task.line ?: task.app.orEmpty(),
            chip = AppStrings.get(ctx, if (task.paused) R.string.live_chip_paused else R.string.live_chip_phone),
            publicText = title,
            sinceMs = phoneSince,
            packId = packId,
            mood = "working",
            phoneTaskId = task.id,
        )
    }

    private fun post(ctx: Context, c: LiveContent, promotable: Boolean) {
        val nm = nm(ctx)
        ensureChannel(ctx, nm)
        val color = ThemeAccent.notificationColor(ctx)
        val picture = c.packId?.let { portraitOf(ctx, it, c.mood) }
        // Task card: the brand X is the status-bar icon — the compact island shows it (single
        // colour, the system tints it) beside the state word, matching the iOS island's left side.
        // The tinted state template is the large icon, visible in the expanded card and lock
        // screen where the coloured icon earns its place. The pet path keeps its own icon set.
        val stateIcon = c.stateIconRes()
        val tint = c.statusColor()
        val accent = tint ?: color
        val textContent: CharSequence? = if (c.text.isEmpty()) {
            null
        } else if (tint != null && (c.kind == LiveContent.Kind.DONE || c.kind == LiveContent.Kind.FAILED || c.kind == LiveContent.Kind.WAITING_APPROVAL)) {
            SpannableString(c.text).apply {
                setSpan(ForegroundColorSpan(tint), 0, c.text.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        } else {
            c.text
        }
        val largeIcon = if (stateIcon != null) {
            tintStateIcon(ctx, stateIcon, tint)
        } else {
            picture?.let(Icon::createWithBitmap) ?: Icon.createWithResource(ctx, R.mipmap.ic_launcher)
        }
        val builder = Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(smallIcon())
            .setColor(accent)
            .setContentTitle(c.title)
            .setContentText(textContent)
            // Keep `ongoing = true` for promoted Live Updates / island states
            // including terminal states (done/failed/stopped/ended), so the
            // island updates into the finished state instead of being demoted
            // off the island. Viewing the session clears the store and cancels
            // the card; `setTimeoutAfter` bounds it to 1 hour otherwise.
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(if (c.busy) Notification.CATEGORY_PROGRESS else Notification.CATEGORY_STATUS)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion(ctx, c, accent))
            .setContentIntent(openIntent(ctx, c))
            .setTimeoutAfter(if (c.ending) ENDING_TIMEOUT_MS else TIMEOUT_MS)
        // Ask for a Live Update only where this phone would take one. Else the card is a plain
        // ongoing notification — still posted, so a finished round stays reachable (spec §3).
        if (promotable) builder.addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true) })
        val since = c.sinceMs
        if (since != null && !c.ending) builder.setWhen(since).setShowWhen(true).setUsesChronometer(true) else builder.setShowWhen(false)
        builder.setLargeIcon(largeIcon)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            builder.setStyle(
                if (c.busy) {
                    Notification.ProgressStyle()
                        .setProgressSegments(listOf(Notification.ProgressStyle.Segment(1).setColor(accent)))
                        .setProgressIndeterminate(true)
                } else {
                    Notification.BigTextStyle().bigText(textContent ?: c.text)
                },
            )
            c.chipWords?.let(builder::setShortCriticalText)
        } else if (c.busy) {
            builder.setProgress(0, 0, true)
        } else {
            builder.setStyle(Notification.BigTextStyle().bigText(textContent ?: c.text))
        }
        if (c.kind == LiveContent.Kind.PHONE && c.phoneTaskId != null) {
            val stop = PendingIntent.getService(
                ctx, ID, DshService.phoneStopIntent(ctx, c.phoneTaskId),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            builder.addAction(Notification.Action.Builder(null, AppStrings.get(ctx, R.string.service_stop_phone), stop).build())
        }
        XiaomiFocus.apply(ctx, builder, c, largeIcon)
        val n = builder.build()
        lastNotification = n
        nm.notify(ID, n)
    }

    /** The lock screen's version when it hides sensitive content: no title, no line. */
    private fun publicVersion(ctx: Context, c: LiveContent, color: Int): Notification {
        val builder = Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(smallIcon())
            .setColor(color)
            .setContentTitle(AppStrings.APP_NAME)
            .setContentText(c.publicText)
            .setOngoing(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) c.chipWords?.let(builder::setShortCriticalText)
        return builder.build()
    }

    private fun openIntent(ctx: Context, c: LiveContent): PendingIntent {
        val session = c.sessionId
        val host = c.host
        if (session != null && host != null) return ChatNotifier(ctx).sessionIntent(session, host, "live", c.eventId, ID)
        return PendingIntent.getActivity(
            ctx, ID, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    /**
     * The state template as a large icon, tinted to the state's color. The iOS templates are
     * single-color alpha masks, so a Canvas PorterDuff recolor is a faithful stand-in for the
     * platform's template rendering. [tint] null: uncolored.
     */
    private fun tintStateIcon(ctx: Context, res: Int, tint: Int?): Icon {
        val drawable = androidx.core.content.ContextCompat.getDrawable(ctx, res)
            ?: return Icon.createWithResource(ctx, res)
        // A freshly loaded BitmapDrawable (the state_*.png masks) has empty bounds; a
        // VectorDrawable carries its own intrinsic size. Size it explicitly, else the
        // 0×0 canvas throws and apply()'s runCatching swallows the whole post.
        val w = drawable.intrinsicWidth.coerceAtLeast(1)
        val h = drawable.intrinsicHeight.coerceAtLeast(1)
        drawable.setBounds(0, 0, w, h)
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        tint?.let { drawable.colorFilter = PorterDuffColorFilter(it, PorterDuff.Mode.SRC_IN) }
        drawable.draw(canvas)
        return Icon.createWithBitmap(bmp)
    }

    /** The pet doing what the activity says, in the shade and in HyperOS's island. */
    private fun portraitOf(ctx: Context, pack: String, mood: String): Bitmap? {
        val key = "$pack/$mood"
        if (key == portraitKey) return portrait
        val px = (PORTRAIT_DP * ctx.resources.displayMetrics.density).toInt().coerceIn(96, 256)
        portrait = PetOverlay.portrait(pack, mood, px)
        portraitKey = key
        return portrait
    }

    private fun ensureChannel(ctx: Context, nm: NotificationManager) {
        if (nm.getNotificationChannel(CHANNEL) != null) return
        // Default importance keeps its status bar icon where nothing promotes it (HyperOS's focus
        // path); it never makes a sound: an update is not news.
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, AppStrings.get(ctx, R.string.live_channel), NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = AppStrings.get(ctx, R.string.live_channel_description)
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            },
        )
    }
}
