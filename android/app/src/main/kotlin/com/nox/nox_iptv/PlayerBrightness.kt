// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.Activity
import android.content.res.Resources
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.sqrt

/**
 * The full-screen player's brightness slider on a phone (Dart ScreenBrightness, channel
 * vespertv/brightness): "get" = the phone's own level, "set" level, "release" = the phone's own again.
 * Only VesperTV's window: no permission, the phone's setting stays, and Android drops it by itself when
 * another app shows. Levels are 0..1 along Android's own slider (its curve: half way looks half bright).
 */
object PlayerBrightness {
    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "get" -> result.success(phoneLevel(activity))
            "set" -> {
                apply(activity, toWindow(call.argument<Double>("level") ?: 0.5))
                result.success(null)
            }
            "release" -> {
                apply(activity, WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun apply(activity: Activity, brightness: Float) {
        val attributes = activity.window.attributes
        if (attributes.screenBrightness == brightness) return
        attributes.screenBrightness = brightness
        activity.window.attributes = attributes
    }

    /** Where the slider starts; the middle when the phone doesn't say. */
    private fun phoneLevel(activity: Activity): Double = try {
        val raw = Settings.System.getInt(activity.contentResolver, Settings.System.SCREEN_BRIGHTNESS)
        val id = Resources.getSystem()
            .getIdentifier("config_screenBrightnessSettingMaximum", "integer", "android")
        val share = share(raw, if (id != 0) Resources.getSystem().getInteger(id) else 255)
        toSlider(share * topOfSetting(Build.MANUFACTURER, Build.VERSION.SDK_INT))
    } catch (_: Exception) {
        0.5
    }

    /** The setting is 0-255 on most phones, 0-2047 or 0-4095 on some, whatever they declare. */
    internal fun share(raw: Int, declaredMax: Int): Double {
        var max = if (declaredMax > 0) declaredMax else 255
        while (raw > max && max < 65535) max = max * 2 + 1
        return (raw.toDouble() / max).coerceIn(0.0, 1.0)
    }

    /**
     * How bright the setting's top is for a window (1 = all the screen can do). Xiaomi keeps the rest for
     * sunlight: a 17 Pro Max said 50 of 255 at 0.0718 (owner, 2026-12-31), its second screen 255 at
     * 0.375. Without it the slider starts too high there and the first touch flashes.
     */
    internal fun topOfSetting(manufacturer: String, sdk: Int): Double =
        if (sdk >= 34 && manufacturer.equals("Xiaomi", ignoreCase = true)) 0.37 else 1.0

    // Android's slider curve (SystemUI BrightnessUtils, hybrid log-gamma).
    private const val R = 0.5
    private const val A = 0.17883277
    private const val B = 0.28466892
    private const val C = 0.55991073

    /**
     * Not quite 0 (a black screen on some old phones). Android raises it to the darkest the screen can
     * do, 0.00037 on a Xiaomi 17 Pro Max: 1 / 255 was ten times brighter than its own darkest.
     */
    internal const val DARKEST = 0.0003

    internal fun toWindow(slider: Double): Float {
        val s = slider.coerceIn(0.0, 1.0)
        val light = if (s <= R) (s / R) * (s / R) else exp((s - C) / A) + B
        return (DARKEST + (1 - DARKEST) * (light / 12).coerceIn(0.0, 1.0)).toFloat()
    }

    internal fun toSlider(window: Double): Double {
        val light = ((window - DARKEST) / (1 - DARKEST)).coerceIn(0.0, 1.0) * 12
        return (if (light <= 1) sqrt(light) * R else A * ln(light - B) + C).coerceIn(0.0, 1.0)
    }
}
