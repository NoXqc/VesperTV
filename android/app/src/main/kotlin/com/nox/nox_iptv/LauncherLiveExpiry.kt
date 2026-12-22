package com.nox.nox_iptv

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.tvprovider.media.tv.PreviewChannelHelper
import androidx.tvprovider.media.tv.PreviewProgram
import androidx.tvprovider.media.tv.TvContractCompat
import org.json.JSONObject
import java.text.ParsePosition
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/**
 * The "Live now in Sports" row shows scores, so it must not outlive the app keeping it current.
 * Dart re-sends it every few minutes while VesperTV runs in the background (and says it's still
 * there while it's on screen); each time, [fresh] moves this alarm [FRESH_MS] ahead. If Android
 * stops or freezes the app, the alarm fires and empties the row: no game stays "live" with an old
 * score after it ended. The next send (the app hidden again, or 20 s after a launch) fills it.
 * "Today's games" keeps its games to come without the app, each until a while after its start.
 */
class LauncherLiveExpiry : BroadcastReceiver() {
    companion object {
        private const val TAG = "VesperLauncher"
        private const val PREFS = "vesper_launcher_native"
        private const val KEY = "live_fresh_until"
        const val CHANNEL_ID = "live"
        const val FRESH_MS = 20 * 60_000L

        /** "Today's games": each card has its own end ([until]), kept here by card key. */
        const val TODAY_ID = "today"
        private const val KEY_GAMES = "today_until"

        /**
         * When a game's card goes unless the app sends or confirms it again: one to come 20 min
         * after its start (the app is there by then, or it can't say it has begun), one on 20 min
         * from [now], a final an hour from [now]. Yesterday's games never stay.
         */
        fun until(state: String?, startMs: Long?, now: Long): Long = when (state) {
            "pre" -> (startMs ?: now) + FRESH_MS
            "final" -> now + 3 * FRESH_MS
            else -> now + FRESH_MS
        }

        /** [text]: ISO 8601 UTC, as Dart writes it; a day alone (no time known) = the end of that day here. */
        fun startMs(text: String?): Long? {
            if (text != null && text.length == 10) {
                val day = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).parse(text, ParsePosition(0)) ?: return null
                return day.time + 24 * 60 * 60_000L
            }
            if (text == null || text.length < 19 || !text.endsWith("Z")) return null
            // Not java.time: missing on Android 7.
            val f = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.ROOT)
            f.timeZone = TimeZone.getTimeZone("UTC")
            return f.parse(text.substring(0, 19), ParsePosition(0))?.time
        }

        /** Today's games were sent: [items], or none (the row is empty / gone). */
        fun games(context: Context, items: List<Map<String, Any?>>) {
            val now = System.currentTimeMillis()
            val all = JSONObject()
            for (m in items) {
                val key = m["key"] as? String ?: continue
                val link = m["link"] as? Map<*, *>
                val state = link?.get("state") as? String
                all.put(key, JSONObject().put("s", state ?: "live")
                    .put("u", until(state, startMs(link?.get("start") as? String), now)))
            }
            saveGames(context, all)
        }

        /** The app is there and nothing changed: games on or over stay a while longer. */
        fun gamesAlive(context: Context) {
            val all = savedGames(context)
            val now = System.currentTimeMillis()
            for (key in all.keys()) {
                val g = all.getJSONObject(key)
                if (g.getString("s") != "pre") g.put("u", until(g.getString("s"), null, now))
            }
            saveGames(context, all)
        }

        private fun savedGames(context: Context): JSONObject = try {
            JSONObject(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY_GAMES, null) ?: "{}")
        } catch (e: org.json.JSONException) {
            JSONObject()
        }

        private fun saveGames(context: Context, all: JSONObject) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val alarms = context.getSystemService(AlarmManager::class.java) ?: return
            val next = all.keys().asSequence().map { all.getJSONObject(it).getLong("u") }.minOrNull()
            if (next == null) {
                prefs.edit().remove(KEY_GAMES).apply()
                alarms.cancel(pending(context, GAMES_REQUEST))
                return
            }
            prefs.edit().putString(KEY_GAMES, all.toString()).apply()
            alarms.set(AlarmManager.RTC, next, pending(context, GAMES_REQUEST))
        }

        private fun expireGames(context: Context) {
            val all = savedGames(context)
            if (all.length() == 0) return
            val now = System.currentTimeMillis()
            val over = all.keys().asSequence().filter { all.getJSONObject(it).getLong("u") <= now + 5_000L }.toSet()
            if (over.isNotEmpty()) {
                val removed = clear(context, TODAY_ID) { it in over }
                over.forEach { all.remove(it) }
                Log.i(TAG, "today's games not refreshed: removed $removed cards, ${all.length()} left")
            }
            saveGames(context, all)
        }

        /** Live cards were sent or confirmed ([hasCards]), or the row is empty / gone. */
        fun fresh(context: Context, hasCards: Boolean) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val alarms = context.getSystemService(AlarmManager::class.java) ?: return
            val pending = pending(context)
            if (!hasCards) {
                prefs.edit().remove(KEY).apply()
                alarms.cancel(pending)
                return
            }
            val until = System.currentTimeMillis() + FRESH_MS
            prefs.edit().putLong(KEY, until).apply()
            // Not a wakeup: a box asleep has no launcher on screen; it fires on waking.
            alarms.set(AlarmManager.RTC, until, pending)
        }

        private const val LIVE_REQUEST = 0x11FE
        private const val GAMES_REQUEST = 0x11FF

        private fun pending(context: Context, request: Int = LIVE_REQUEST): PendingIntent = PendingIntent.getBroadcast(
            context, request,
            Intent(context, LauncherLiveExpiry::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        /** Removes [row]'s cards that [which] picks by key (the row itself stays). */
        private fun clear(context: Context, row: String, which: (String?) -> Boolean): Int {
            val helper = PreviewChannelHelper(context)
            val resolver = context.contentResolver
            var removed = 0
            for (c in helper.allChannels) {
                if (c.internalProviderId != row) continue
                if (c.packageName != null && c.packageName != context.packageName) continue
                resolver.query(
                    TvContractCompat.buildPreviewProgramsUriForChannel(c.id),
                    PreviewProgram.PROJECTION, null, null, null
                )?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val card = PreviewProgram.fromCursor(cursor)
                        if (!which(card.internalProviderId)) continue
                        helper.deletePreviewProgram(card.id)
                        removed++
                    }
                }
            }
            return removed
        }

        private fun expire(context: Context) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val until = prefs.getLong(KEY, 0L)
            if (until == 0L) return
            if (System.currentTimeMillis() < until - 5_000L) {
                // Refreshed since this alarm was set (an older alarm firing late).
                context.getSystemService(AlarmManager::class.java)
                    ?.set(AlarmManager.RTC, until, pending(context))
                return
            }
            val removed = clear(context, CHANNEL_ID) { true }
            prefs.edit().remove(KEY).apply()
            Log.i(TAG, "live row not refreshed for ${FRESH_MS / 60_000} min: removed $removed cards")
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val result = goAsync()
        val app = context.applicationContext
        Thread {
            try {
                expire(app)
                expireGames(app)
            } catch (e: Exception) {
                // No TvProvider (the row was never sent), or it refused us.
                Log.w(TAG, "live row expiry failed", e)
            } finally {
                result.finish()
            }
        }.start()
    }
}
