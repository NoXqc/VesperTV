// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/**
 * Recordings > the videos on a USB drive or SD card (MethodChannel
 * `vespertv/usb_videos`; Dart: lib/services/usb_videos.dart). Read only.
 *
 * Android 11+ shows an app a drive's videos through MediaStore, once its
 * scanner has read the drive (READ_MEDIA_VIDEO, or READ_EXTERNAL_STORAGE up
 * to 12); older versions show the files themselves.
 */
class UsbVideos(private val activity: Activity) {
    companion object {
        private const val TAG = "VesperUsb"
        const val PERMISSION_REQUEST = 4720
        private const val PREFS = "vesper_usb_videos"
        private const val BLOCKED = "blocked"
    }

    private class Drive(val id: String, val name: String, val root: File, val mediaName: String)

    private val worker = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null
    private var asking: MethodChannel.Result? = null
    private var couldExplain = false
    private var receiver: BroadcastReceiver? = null

    fun connect(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "vespertv/usb_videos").also {
            it.setMethodCallHandler(::handle)
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "state" -> result.success(state())
            "ask" -> ask(result)
            "settings" -> result.success(openSettings())
            "watch" -> { watch(call.arguments == true); result.success(null) }
            "list" -> worker.execute {
                val r = try {
                    list()
                } catch (e: Throwable) {
                    Log.w(TAG, "list failed: ${e.javaClass.simpleName}")
                    mapOf("files" to "[]", "scanning" to false)
                }
                activity.runOnUiThread { result.success(r) }
            }
            else -> result.notImplemented()
        }
    }

    private fun state(): Map<String, Any> = mapOf(
        "granted" to granted(),
        "blocked" to (!granted() && prefs().getBoolean(BLOCKED, false)),
        "drives" to drives().map { mapOf("id" to it.id, "name" to it.name) },
    )

    // ------------------------------------------------------------ the drives

    private fun drives(): List<Drive> {
        val out = LinkedHashMap<String, Drive>()
        val sm = activity.getSystemService(Context.STORAGE_SERVICE) as? StorageManager
        for (v in sm?.storageVolumes.orEmpty()) {
            if (v.isPrimary || !v.isRemovable) continue
            if (v.state != Environment.MEDIA_MOUNTED &&
                v.state != Environment.MEDIA_MOUNTED_READ_ONLY) continue
            val root = (if (Build.VERSION.SDK_INT >= 30) v.directory else null)
                ?: v.uuid?.let { File("/storage/$it") } ?: continue
            val media = (if (Build.VERSION.SDK_INT >= 30) v.mediaStoreVolumeName else null)
                ?: root.name.lowercase()
            out[root.path] = Drive(root.name, v.getDescription(activity) ?: root.name, root, media)
        }
        // Boxes that show the drive to apps only here (where recordings go).
        for (dir in activity.getExternalFilesDirs(null).filterNotNull()) {
            val root = File(dir.absolutePath.substringBefore("/Android/"))
            if (root.path in out) continue
            val removable = try { Environment.isExternalStorageRemovable(dir) } catch (_: Exception) { false }
            if (removable) out[root.path] = Drive(root.name, root.name, root, root.name.lowercase())
        }
        return out.values.toList()
    }

    private fun list(): Map<String, Any> {
        if (!granted()) return mapOf("files" to "[]", "scanning" to false)
        val files = JSONArray()
        val counts = ArrayList<String>()
        for (d in drives()) {
            val found = LinkedHashMap<String, UsbVideoFile>()
            if (Build.VERSION.SDK_INT >= 30) fromMediaStore(d, found)
            val indexed = found.size
            if (found.isEmpty()) UsbVideoWalk.walk(d.root, found)
            counts.add("$indexed indexed, ${found.size} in all")
            for (f in found.values) {
                files.put(JSONObject().put("path", f.path).put("size", f.size)
                    .put("modified", f.modified).put("durationMs", f.durationMs).put("drive", d.id))
            }
        }
        val scanning = scanning()
        Log.i(TAG, "list: ${counts.size} drive(s): ${counts.joinToString("; ")}${if (scanning) " (Android is still reading)" else ""}")
        return mapOf("files" to files.toString(), "scanning" to scanning)
    }

    private fun fromMediaStore(d: Drive, out: MutableMap<String, UsbVideoFile>) {
        val columns = arrayOf(MediaStore.Video.Media.DATA, MediaStore.Video.Media.SIZE,
            MediaStore.Video.Media.DATE_MODIFIED, MediaStore.Video.Media.DURATION)
        try {
            activity.contentResolver.query(MediaStore.Video.Media.getContentUri(d.mediaName),
                columns, null, null, null)?.use { c ->
                while (c.moveToNext() && out.size < UsbVideoWalk.MAX) {
                    val path = c.getString(0) ?: continue
                    if (UsbVideoWalk.skipped(path.removePrefix(d.root.path))) continue
                    // Not scanned yet (just copied): Android has the name, not the size.
                    val size = c.getLong(1).takeIf { it > 0 } ?: File(path).length()
                    if (size <= 0) continue
                    out[path] = UsbVideoFile(path, size, c.getLong(2) * 1000, c.getLong(3))
                }
            }
        } catch (e: Exception) {
            // The drive isn't in MediaStore (yet): its volume name is unknown there.
            Log.i(TAG, "MediaStore: ${e.javaClass.simpleName}")
        }
    }

    /** Android's scanner is reading a drive: its list grows until it's done. */
    private fun scanning(): Boolean = Build.VERSION.SDK_INT >= 30 && try {
        activity.contentResolver.query(MediaStore.getMediaScannerUri(),
            arrayOf(MediaStore.MEDIA_SCANNER_VOLUME), null, null, null)?.use {
            // Always one row: no name in it = nothing is being read.
            it.moveToFirst() && (it.getString(0) ?: MediaStore.VOLUME_INTERNAL) != MediaStore.VOLUME_INTERNAL
        } ?: false
    } catch (_: Exception) { false }

    // -------------------------------------------------------- the permission

    private val permission =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_VIDEO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    private fun prefs() = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun granted() =
        ContextCompat.checkSelfPermission(activity, permission) == PackageManager.PERMISSION_GRANTED

    /** True = allowed. Refused for good is kept ([BLOCKED]): only Android's own page can turn it on then. */
    private fun ask(result: MethodChannel.Result) {
        if (granted()) { result.success(true); return }
        if (asking != null) { result.success(false); return }
        asking = result
        couldExplain = ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)
        ActivityCompat.requestPermissions(activity, arrayOf(permission), PERMISSION_REQUEST)
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST) return false
        val ok = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        // "Don't ask again": Android stops offering the reason after having offered it once.
        // A window that was only closed doesn't count.
        if (ok) prefs().edit().remove(BLOCKED).apply()
        else if (couldExplain && !ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)) {
            prefs().edit().putBoolean(BLOCKED, true).apply()
        }
        Log.i(TAG, "permission: ${if (ok) "allowed" else "refused"}")
        asking?.success(ok)
        asking = null
        return true
    }

    private fun openSettings(): Boolean = try {
        activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", activity.packageName, null)))
        true
    } catch (_: Exception) { false }

    // ----------------------------------------------- plugged in / pulled out

    private fun watch(on: Boolean) {
        if (on == (receiver != null)) return
        receiver?.let {
            try { activity.unregisterReceiver(it) } catch (_: Exception) {}
            receiver = null
            return
        }
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                Log.i(TAG, "storage: ${intent.action?.substringAfterLast('.')}")
                channel?.invokeMethod("changed", null)
            }
        }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_MEDIA_MOUNTED)
            addAction(Intent.ACTION_MEDIA_UNMOUNTED)
            addAction(Intent.ACTION_MEDIA_EJECT)
            addAction(Intent.ACTION_MEDIA_REMOVED)
            addAction(Intent.ACTION_MEDIA_BAD_REMOVAL)
            addAction(Intent.ACTION_MEDIA_SCANNER_FINISHED)
            addDataScheme("file")
        }
        // Exported: the scanner's message comes from Android's media app, not from the system
        // itself. All it can do here is have the list read again.
        ContextCompat.registerReceiver(activity, r, filter, ContextCompat.RECEIVER_EXPORTED)
        receiver = r
    }

    fun close() {
        watch(false)
        asking?.success(false)
        asking = null
        channel?.setMethodCallHandler(null)
        channel = null
        worker.shutdown()
    }
}

/** A video on the drive; times in ms, 0 = not known. */
class UsbVideoFile(val path: String, val size: Long, val modified: Long, val durationMs: Long = 0)

/** Reads the drive's own folders (Android 10 and older, or a drive MediaStore doesn't have). */
object UsbVideoWalk {
    const val MAX = 5000
    private const val DEPTH = 8
    private val VIDEO = setOf("mkv", "mp4", "m4v", "avi", "ts", "m2ts", "mts", "webm", "mov",
        "mpg", "mpeg", "flv", "3gp", "wmv")
    private val NOT_HERE = setOf("android", "lost.dir", "system volume information", "\$recycle.bin", "found.000")

    /** Hidden folders, the bins, and apps' own folders (VesperTV's recordings have their own list). */
    fun skipped(relative: String): Boolean = relative.split('/')
        .filter { it.isNotEmpty() }
        .let { parts ->
            parts.any { it.startsWith(".") } || parts.dropLast(1).any { it.lowercase() in NOT_HERE }
        }

    fun isVideo(name: String) = name.substringAfterLast('.', "").lowercase() in VIDEO

    fun walk(root: File, out: MutableMap<String, UsbVideoFile>, depth: Int = 0) {
        for (f in root.listFiles().orEmpty()) {
            if (out.size >= MAX) return
            if (f.name.startsWith(".")) continue
            if (f.isDirectory) {
                if (depth < DEPTH && f.name.lowercase() !in NOT_HERE) walk(f, out, depth + 1)
            } else if (isVideo(f.name) && f.length() > 0) {
                out[f.path] = UsbVideoFile(f.path, f.length(), f.lastModified())
            }
        }
    }
}
