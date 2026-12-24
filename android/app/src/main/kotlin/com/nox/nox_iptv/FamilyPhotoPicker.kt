// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * Family photos > Send a photo (channel `vespertv/family_photos`, Dart `FamilyPhotoPicker`): Android's
 * own photo picker, several at once, no permission to the gallery. Phones without it (before Android 13
 * without Google's update) get the system's file chooser for pictures.
 *
 * `pick` {max} -> the paths of copies in the cache folder, [] when closed. Dart makes its own JPEG of
 * each and deletes the copy; what a killed app left behind goes at the next pick.
 */
class FamilyPhotoPicker(private val activity: Activity) {
    companion object {
        const val CHANNEL = "vespertv/family_photos"
        const val PICK_REQUEST = 4718

        // MediaStore.ACTION_PICK_IMAGES / EXTRA_PICK_IMAGES_MAX: named there since API 33, there on
        // Android 11 and 12 too once Google Play has updated the system's media part.
        private const val ACTION_PICK_IMAGES = "android.provider.action.PICK_IMAGES"
        private const val EXTRA_PICK_IMAGES_MAX = "android.provider.extra.PICK_IMAGES_MAX"

        /** Larger than any photo; a video that slipped through isn't copied. */
        const val MAX_BYTES = 80L * 1024 * 1024

        /** Copies [input] to [target], false (and no file) past [max]. */
        fun copy(input: InputStream, target: File, max: Long = MAX_BYTES): Boolean {
            var total = 0L
            var whole = true
            target.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    total += n
                    if (total > max) {
                        whole = false
                        break
                    }
                    output.write(buffer, 0, n)
                }
            }
            if (!whole || total == 0L) target.delete()
            return whole && total > 0L
        }
    }

    private val folder get() = File(activity.cacheDir, "family_photos_picked")
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var max = 1

    fun connect(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "pick") return result.notImplemented()
        if (pending != null) return result.error("BUSY", "The photo picker is open", null)
        max = (call.argument<Number>("max")?.toInt() ?: 1).coerceIn(1, 50)
        val picker = Intent(ACTION_PICK_IMAGES).apply {
            type = "image/*"
            // The system refuses 1 here: one photo is the picker without it.
            if (max > 1) putExtra(EXTRA_PICK_IMAGES_MAX, max)
        }
        val chooser = Intent(Intent.ACTION_GET_CONTENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, max > 1)
        }
        pending = result
        if (!open(picker) && !open(chooser)) {
            pending = null
            result.error("NO_PICKER", "No photo picker on this device", null)
        }
    }

    private fun open(intent: Intent): Boolean = try {
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, PICK_REQUEST)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val result = pending ?: return true
        pending = null
        val uris = if (resultCode == Activity.RESULT_OK) chosen(data) else emptyList()
        if (uris.isEmpty()) {
            result.success(emptyList<String>())
            return true
        }
        try {
            // A photo in the cloud is downloaded while it is read.
            worker.execute {
                folder.deleteRecursively()
                folder.mkdirs()
                val paths = uris.take(max).mapNotNull(::copy)
                activity.runOnUiThread {
                    if (paths.isEmpty()) result.error("UNREADABLE", "The photos could not be read", null)
                    else result.success(paths)
                }
            }
        } catch (_: RejectedExecutionException) {
            result.success(emptyList<String>())
        }
        return true
    }

    private fun chosen(data: Intent?): List<Uri> {
        val clip = data?.clipData
        val several = if (clip == null) emptyList() else (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        return several.ifEmpty { listOfNotNull(data?.data) }
    }

    private fun copy(uri: Uri): String? = try {
        val target = File(folder, UUID.randomUUID().toString())
        val whole = activity.contentResolver.openInputStream(uri)?.use { copy(it, target) } ?: false
        if (whole) target.path else null
    } catch (_: Exception) {
        null
    }

    fun close() {
        pending?.success(emptyList<String>())
        pending = null
        worker.shutdown()
    }
}
