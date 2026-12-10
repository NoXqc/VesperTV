// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.app.Activity
import android.app.Instrumentation
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.KeyEvent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * Remote assistance (dev-notes/remote-assist.md), channel `vespertv/assist`:
 *  - `encodeJpeg {rgba, w, h, q}`: a captured screen (Flutter's raw RGBA) as JPEG, off the main thread.
 *  - `key {code, hold}`: a helper's press, dispatched to this activity like the remote's own (same path:
 *    RemoteKeyService aside, Flutter and every key handler see it as a real press). [hold] > 0 = a long
 *    press with the usual repeats (400 ms, then every 50 ms), so hold menus open.
 * Only VesperTV's own window: no permission, never another app.
 */
class RemoteAssistBridge(private val activity: Activity) {
    private val main = Handler(Looper.getMainLooper())

    // One thread each for the app's life (an activity made again must not
    // add threads), and at most [MAX_PENDING] presses waiting: a flood of
    // long holds is dropped instead of playing out for minutes.
    companion object {
        private val encoder = Executors.newSingleThreadExecutor()
        private val injector = Executors.newSingleThreadExecutor()
        private val instrumentation = Instrumentation()
        private val pending = AtomicInteger(0)
        private const val MAX_PENDING = 12
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "encodeJpeg" -> encode(call, result)
            "key" -> {
                val code = call.argument<Int>("code") ?: return result.error("bad", null, null)
                val hold = (call.argument<Int>("hold") ?: 0).coerceIn(0, 5000)
                press(code, hold.toLong())
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun encode(call: MethodCall, result: MethodChannel.Result) {
        val rgba = call.argument<ByteArray>("rgba")
        val w = call.argument<Int>("w") ?: 0
        val h = call.argument<Int>("h") ?: 0
        val q = (call.argument<Int>("q") ?: 60).coerceIn(20, 95)
        if (rgba == null || w <= 0 || h <= 0 || rgba.size < w * h * 4) {
            return result.error("bad", "frame", null)
        }
        encoder.execute {
            try {
                val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                // Bitmap's ARGB_8888 memory order is R, G, B, A: Flutter's rawRgba as is.
                bmp.copyPixelsFromBuffer(ByteBuffer.wrap(rgba, 0, w * h * 4))
                val out = ByteArrayOutputStream(64 * 1024)
                bmp.compress(Bitmap.CompressFormat.JPEG, q, out)
                bmp.recycle()
                val bytes = out.toByteArray()
                main.post { result.success(bytes) }
            } catch (e: Throwable) {
                main.post { result.error("encode", e.javaClass.simpleName, null) }
            }
        }
    }

    private fun event(down: Long, at: Long, action: Int, code: Int, repeat: Int): KeyEvent {
        val dpad = code in 19..23
        return KeyEvent(
            down, at, action, code, repeat, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0,
            if (dpad) InputDevice.SOURCE_DPAD else InputDevice.SOURCE_KEYBOARD,
        )
    }

    /**
     * Through Android's input pipeline into this app's own window (no permission needed for one's own
     * window): Back then reaches the window's back callbacks like the remote's own Back. A press dispatched
     * straight to the activity skips that stage, and Back did nothing there (Android TV 14 emulator).
     * Not allowed (another window on top, older firmware) = dispatched to the activity, Back = onBackPressed.
     */
    private fun press(code: Int, hold: Long) {
        if (pending.incrementAndGet() > MAX_PENDING) {
            pending.decrementAndGet()
            return
        }
        injector.execute {
          try {
            val down = SystemClock.uptimeMillis()
            if (!inject(event(down, down, KeyEvent.ACTION_DOWN, code, 0))) return@execute fallback(code, hold)
            if (hold > 0) {
                // the remote's own rhythm: first repeat after 400 ms, then every 50 ms
                val end = down + hold
                var next = down + 400
                var repeat = 0
                while (next < end) {
                    sleepUntil(next)
                    inject(event(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_DOWN, code, ++repeat))
                    next += 50
                }
                sleepUntil(end)
            }
            inject(event(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, code, 0))
          } finally {
            pending.decrementAndGet()
          }
        }
    }

    private fun sleepUntil(at: Long) {
        val wait = at - SystemClock.uptimeMillis()
        if (wait > 0) Thread.sleep(wait)
    }

    private fun inject(e: KeyEvent): Boolean = try {
        instrumentation.sendKeySync(e)
        true
    } catch (e: Throwable) {
        false
    }

    private fun fallback(code: Int, hold: Long) {
        main.post {
            // Back: only the back callbacks. Its key events too could pop twice
            // (a screen's own Back handling, then onBackPressed).
            if (code == KeyEvent.KEYCODE_BACK) {
                @Suppress("DEPRECATION")
                activity.onBackPressed()
                return@post
            }
            val down = SystemClock.uptimeMillis()
            activity.dispatchKeyEvent(event(down, down, KeyEvent.ACTION_DOWN, code, 0))
            main.postDelayed({
                activity.dispatchKeyEvent(event(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, code, 0))
            }, hold.coerceAtLeast(30))
        }
    }
}
