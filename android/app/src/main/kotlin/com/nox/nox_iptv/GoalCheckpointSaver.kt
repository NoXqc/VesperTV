// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.content.SharedPreferences
import java.util.concurrent.Executor

/**
 * Saves the goal alerts' checkpoint without the main thread waiting for the storage. During a game
 * it is saved about every 30 s, and `commit()` on the main thread (which Flutter draws on) froze
 * the picture and the remote for as long as the storage took: 31 s on a SHIELD (GitHub #76,
 * LOG-X4F87C), 8.8 and 11.7 s on another one (LOG-LVME7M, LOG-8KSTZK).
 *
 * `commit()` on [disk], not `apply()`: Android waits for every open `apply()` on the main thread
 * when the app is left or a service ends, so the freeze would only move there.
 *
 * [disk] runs one save at a time, for the app and for [SportsGoalService]: comparing and setting
 * stay one step.
 */
class GoalCheckpointSaver(
    private val disk: Executor,
    /** Where the answer is given (the main thread). */
    private val main: Executor,
) {
    /**
     * Saves [data] under [key] if [allowed] still says so and the value is still [expected].
     * [done]: whether it is on the storage.
     */
    fun save(
        prefs: SharedPreferences,
        key: String,
        expected: String?,
        data: String,
        allowed: () -> Boolean,
        done: (Boolean) -> Unit,
    ) = disk.execute {
        val saved = try {
            allowed() && prefs.getString(key, null) == expected &&
                prefs.edit().putString(key, data).commit()
        } catch (_: RuntimeException) {
            false
        }
        main.execute { done(saved) }
    }
}
