// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

/**
 * News "Read it" on Android phones (GitHub #58): keeps Android from freezing the app and its
 * TextToSpeech engine while the screen is off or VesperTV is in the background, with a
 * notification showing the story's title and a Stop button.
 *
 * Started as soon as reading begins (while VesperTV is still on screen, because Android 12+
 * refuses foreground services started in the background). Ends with the story, on Stop (in the
 * app or notification), on audio focus loss, when VesperTV is swiped away, or when VoiceBridge
 * disposes. Never logs the story's words.
 */
class NewsReadService : Service() {
    companion object {
        private const val TAG = "VesperNewsRead"
        private const val ACTION_STOP = "com.nox.nox_iptv.NEWS_READ_STOP"
        private const val ACTION_STOP_USER = "com.nox.nox_iptv.NEWS_READ_STOP_USER"
        private const val CHANNEL_ID = "vespertv_news_read"
        private const val NOTIFICATION_ID = 4717
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_STOP = "stop"
        private const val EXTRA_CHANNEL = "channel"
        private const val MAX_WAKE_MS = 2L * 60L * 60L * 1000L

        /**
         * Asked to start and not stopped since (same race-safe pattern as MusicServerService:
         * cleared only when stopSelfResult confirms no newer start arrived).
         */
        @Volatile
        private var started = false

        /** Registered by VoiceBridge so notification Stop or swipe-away stops TTS and updates Dart. */
        @Volatile
        var onStopRequested: (() -> Unit)? = null

        /** Starts the service, or updates its notification while running. */
        fun start(context: Context, title: String, stopLabel: String, channelName: String?): Boolean {
            val intent = Intent(context, NewsReadService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_STOP, stopLabel)
                .putExtra(EXTRA_CHANNEL, channelName)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                started = true
                true
            } catch (e: Exception) {
                // Reading still proceeds even if the system refuses the foreground service.
                Log.w(TAG, "not started: ${e.javaClass.simpleName}")
                false
            }
        }

        /**
         * Stops the service via a queued stop command (never raw stopService ahead of a pending
         * startForegroundService, which would crash on Android 8+).
         */
        fun stop(context: Context) {
            if (!started) return
            val intent = Intent(context, NewsReadService::class.java).setAction(ACTION_STOP)
            try {
                context.startService(intent)
            } catch (e: Exception) {
                Log.w(TAG, "stop command refused (${e.javaClass.simpleName}), stopping directly")
                try {
                    context.stopService(Intent(context, NewsReadService::class.java))
                    started = false
                } catch (_: Exception) {
                }
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action == ACTION_STOP || action == ACTION_STOP_USER) {
            val fromUser = action == ACTION_STOP_USER
            releaseWakeLock()
            leaveForeground()
            if (stopSelfResult(startId)) {
                started = false
                Log.i(TAG, if (fromUser) "off (notification)" else "off")
            }
            if (fromUser) {
                onStopRequested?.invoke()
            }
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: "News"
        val stopLabel = intent?.getStringExtra(EXTRA_STOP)?.takeIf { it.isNotBlank() } ?: "Stop"
        val channelName = intent?.getStringExtra(EXTRA_CHANNEL)
        if (!goForeground(notification(title, stopLabel, channelName))) {
            if (stopSelfResult(startId)) started = false
            return START_NOT_STICKY
        }
        acquireWakeLock()
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        if (RearMusic.isRearTask(rootIntent)) return
        Log.i(TAG, "off (task removed)")
        onStopRequested?.invoke()
        releaseWakeLock()
        leaveForeground()
        started = false
        stopSelf()
    }

    override fun onDestroy() {
        releaseWakeLock()
        leaveForeground()
        super.onDestroy()
    }

    private fun goForeground(n: Notification): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    n,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                )
            } else {
                startForeground(NOTIFICATION_ID, n)
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "no foreground: ${e.javaClass.simpleName}")
            false
        }
    }

    private fun leaveForeground() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION") stopForeground(true)
            }
        } catch (_: Exception) {
        }
    }

    private fun notification(title: String, stopLabel: String, channelName: String?): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID,
                        channelName?.takeIf { it.isNotBlank() } ?: "News",
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply { setShowBadge(false) }
                )
            } catch (_: Exception) {
            }
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            it.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            it.putExtra(AppFront.EXTRA, "news_read_notification")
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            Intent(this, NewsReadService::class.java).setAction(ACTION_STOP_USER),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        b.setContentTitle(title)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setContentIntent(open)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            b.addAction(
                Notification.Action.Builder(
                    null as Icon?,
                    stopLabel,
                    stopPending,
                ).build()
            )
        } else {
            @Suppress("DEPRECATION")
            b.addAction(0, stopLabel, stopPending)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return b.build()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "VesperTV:news-read").apply {
                setReferenceCounted(false)
                acquire(MAX_WAKE_MS)
            }
        } catch (e: Exception) {
            Log.w(TAG, "no wake lock: ${e.javaClass.simpleName}")
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        wakeLock = null
    }
}
