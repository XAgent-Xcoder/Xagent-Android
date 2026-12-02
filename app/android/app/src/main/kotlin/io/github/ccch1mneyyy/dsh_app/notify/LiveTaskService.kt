package io.github.ccch1mneyyy.dsh_app.notify

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

/**
 * Keeps the process — and with it Dart's live connection and the task-card state machine — up
 * while the card is in a non-terminal state (running / waitingApproval / waitingInput / phone),
 * so locking the screen or switching apps doesn't freeze the socket. It reuses the notification
 * [LiveActivity] already posts (id [LiveActivity.ID], channel [LiveActivity.CHANNEL]) as its
 * foreground notification: 一卡两用, never a second resident entry. The moment the card goes
 * terminal (done / failed / stopped / ended) or is cancelled, [setActive] is told `false` and
 * this service detaches, releases its wake lock and stops — no notification is left behind, so
 * idle state costs nothing.
 *
 * Not sticky: with no card there is nothing to show, so it isn't brought back after the process
 * dies. A restricted [PowerManager.PARTIAL_WAKE_LOCK] is held for the non-terminal window.
 */
class LiveTaskService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = LiveActivity.lastNotification
        if (notification == null) {
            // Race: the card hasn't been posted yet (or is already terminal). Nothing to ride on.
            stopSelf(startId)
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(LiveActivity.ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(LiveActivity.ID, notification)
            }
            acquireWakeLock()
        } catch (e: Exception) {
            Log.w("DshLive", "live task service could not go foreground", e)
            stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "dsh-app:live-task").apply {
            setReferenceCounted(false)
            // Restricted: long enough that the 4-minute refresh never outlives it, but not forever.
            acquire(WAKE_LOCK_TIMEOUT_MS)
        }
    }

    companion object {
        private const val WAKE_LOCK_TIMEOUT_MS = 60 * 60_000L

        @Volatile private var active = false

        /** Starts or stops the service to match [on]; a no-op when it already matches. */
        fun setActive(context: Context, on: Boolean) {
            if (on == active) return
            active = on
            try {
                val intent = Intent(context, LiveTaskService::class.java)
                if (on) context.startForegroundService(intent) else context.stopService(intent)
            } catch (e: Exception) {
                // Background start refused (a vendor policy): the card still shows while the
                // process lives; only the keep-alive is lost, matching the pet's fallback.
                Log.w("DshLive", "live task service ${if (on) "start" else "stop"} refused", e)
                active = false
            }
        }
    }
}
