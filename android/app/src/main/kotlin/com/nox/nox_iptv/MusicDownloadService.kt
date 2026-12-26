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
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import io.flutter.plugin.common.MethodCall

/**
 * Keeps the phone awake and the app alive while songs are being kept ([MusicDownloads]), with a
 * notification that counts them and stops them. The work itself is Dart's: without it (the app swiped
 * away) this stops too, and the songs left carry on at the next start.
 *
 * Android 12+ refuses a start from the background: the downloads then go on for as long as Android
 * leaves the app alone (music playing keeps it alive). Android 15+ allows six hours a day.
 */
class MusicDownloadService : Service() {
    companion object {
        private const val ACTION_STOP = "com.nox.nox_iptv.MUSIC_DOWNLOADS_STOP"
        private const val ACTION_LEAVE = "com.nox.nox_iptv.MUSIC_DOWNLOADS_LEAVE"
        private const val CHANNEL_ID = "vespertv_music_downloads"
        private const val NOTIFICATION_ID = 4719
        private const val MAX_AWAKE_MS = 6 * 60 * 60 * 1000L

        private class Shown(
            val title: String,
            val text: String,
            val stop: String,
            val channel: String,
            val done: Int,
            val total: Int,
        )

        private var shown: Shown? = null
        private var instance: MusicDownloadService? = null

        /** Asked to start and not stopped since. */
        private var started = false

        /** Starts it, or updates its notification when it already runs. False = Android refused. */
        fun keep(context: Context, call: MethodCall): Boolean {
            shown = Shown(
                call.argument<String>("title") ?: "V-Musik",
                call.argument<String>("text") ?: "",
                call.argument<String>("stop") ?: "Stop",
                call.argument<String>("channel") ?: "V-Musik",
                call.argument<Int>("done") ?: 0,
                call.argument<Int>("total") ?: 0,
            )
            instance?.let {
                // Also right after a stop still on its way: it finds this and stays.
                started = true
                it.update()
                return true
            }
            if (started) return true
            return try {
                val intent = Intent(context, MusicDownloadService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent)
                else context.startService(intent)
                started = true
                true
            } catch (e: Exception) {
                Log.w(MusicDownloads.TAG, "not kept alive: ${e.javaClass.simpleName}")
                false
            }
        }

        /** Through a command behind any start on its way, never stopService (MusicServerService). */
        fun stop(context: Context) {
            if (!started) return
            started = false
            try {
                context.startService(Intent(context, MusicDownloadService::class.java).setAction(ACTION_LEAVE))
            } catch (e: Exception) {
                Log.w(MusicDownloads.TAG, "stop refused (${e.javaClass.simpleName})")
                instance?.leave()
            }
        }
    }

    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Foreground first, also for a stop: a start on its way must be answered.
        val kept = foreground()
        when {
            intent?.action == ACTION_STOP -> {
                MusicDownloads.stopPressed()
                started = false
                leave()
            }
            intent?.action == ACTION_LEAVE || !kept -> {
                if (!started || !kept) {
                    started = false
                    leave()
                }
            }
            else -> {
                instance = this
                awake()
            }
        }
        return START_NOT_STICKY
    }

    private fun foreground(): Boolean = try {
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification())
        }
        true
    } catch (e: Exception) {
        // Also when Android 15's six hours a day are used up.
        Log.w(MusicDownloads.TAG, "no foreground: ${e.javaClass.simpleName}")
        false
    }

    private fun awake() {
        if (wake?.isHeld == true) return
        wake = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "VesperTV:music-downloads")
            .apply {
                setReferenceCounted(false)
                acquire(MAX_AWAKE_MS)
            }
    }

    private fun update() {
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFICATION_ID, notification())
        } catch (_: SecurityException) {
        }
    }

    private fun leave() {
        if (instance === this) instance = null
        release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun release() {
        if (wake?.isHeld == true) wake?.release()
        wake = null
    }

    /** Android 15+: the six hours are used up. The songs left wait for the app. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        started = false
        leave()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        release()
        super.onDestroy()
    }

    private fun notification(): Notification {
        val now = shown
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, now?.channel ?: "V-Musik", NotificationManager.IMPORTANCE_LOW)
                    .apply { setShowBadge(false) }
            )
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            it.putExtra(AppFront.EXTRA, "music_downloads_notification")
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val stop = PendingIntent.getService(
            this, 0, Intent(this, MusicDownloadService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL_ID)
        else Notification.Builder(this)
        b.setContentTitle(now?.title ?: "V-Musik")
            .setContentText(now?.text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setContentIntent(open)
        if (now != null && now.total > 0) b.setProgress(now.total, now.done, false)
        @Suppress("DEPRECATION")
        b.addAction(android.R.drawable.ic_menu_close_clear_cancel, now?.stop ?: "Stop", stop)
        if (Build.VERSION.SDK_INT >= 31) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return b.build()
    }
}
