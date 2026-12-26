// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.videoplayer.HelperPieceDataSource
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.URI
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.Executors

/**
 * V-Musik's songs kept on the phone for listening without internet (owner, 2026-12-25). Dart
 * (`MusicDownloads`, lib/services/music/music_downloads.dart) decides what, when and how much; this
 * fetches one song at a time with the player's own connection ([HelperPieceDataSource] behind a VPN),
 * and tells Dart about the network. The songs stay in the app's own folder: no file for other apps.
 *
 * MethodChannel `vespertv/music_downloads`. Dart -> here: `folder`, `free`, `network`, `save` {id,
 * name, url, art}, `cancel`, `keep` {title, text, stop, channel, done, total} ([MusicDownloadService]:
 * the downloads go on with the screen off), `release`. Here -> Dart: `network`, `stop` (the
 * notification's button).
 */
@OptIn(UnstableApi::class)
object MusicDownloads {
    const val TAG = "VMusikSave"
    private const val CHANNEL = "vespertv/music_downloads"

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "vmusik-save") }
    private var channel: MethodChannel? = null
    private var messenger: BinaryMessenger? = null
    private var context: Context? = null
    private var watch: ConnectivityManager.NetworkCallback? = null

    @Volatile
    private var saving: MusicSongSaver? = null

    /** The songs, their lists and covers: out of Android's own backup (backup_rules.xml). */
    fun folder(context: Context) = File(context.filesDir, "vmusik_songs")

    /** [url]'s cover when a kept song brought it along, whatever size is asked. */
    fun cover(context: Context, url: String?): File? {
        if (url == null) return null
        return File(folder(context), "covers/${MusicSongFiles.coverName(url)}").takeIf { it.isFile }
    }

    /** The app's Dart, or V-Musik's own while a car plays with the app closed ([MusicBrain]). */
    fun connect(messenger: BinaryMessenger, context: Context) {
        this.context = context.applicationContext
        this.messenger = messenger
        channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(::handle) }
        watchNetwork(context.applicationContext)
    }

    /** The app's Dart is going: the song on its way is asked again at the next start. */
    fun disconnect() {
        channel?.setMethodCallHandler(null)
        channel = null
        messenger = null
        saving?.cancelled = true
        context?.let { ctx ->
            watch?.let {
                try {
                    (ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager)
                        .unregisterNetworkCallback(it)
                } catch (_: Exception) {
                }
            }
            MusicDownloadService.stop(ctx)
        }
        watch = null
    }

    /** V-Musik's own Dart is going ([messenger] is its engine's). */
    fun forget(messenger: BinaryMessenger) {
        if (this.messenger === messenger) disconnect()
    }

    /** The notification's Stop. */
    fun stopPressed() {
        main.post { channel?.invokeMethod("stop", null) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context ?: return result.error("gone", null, null)
        when (call.method) {
            "folder" -> result.success(folder(ctx).apply { File(this, "covers").mkdirs() }.path)
            "free" -> result.success(ctx.filesDir.usableSpace)
            "network" -> result.success(network(ctx))
            "cancel" -> {
                saving?.cancelled = true
                result.success(null)
            }
            "keep" -> result.success(MusicDownloadService.keep(ctx, call))
            "release" -> {
                MusicDownloadService.stop(ctx)
                result.success(null)
            }
            "save" -> save(ctx, call, result)
            else -> result.notImplemented()
        }
    }

    private fun save(ctx: Context, call: MethodCall, result: MethodChannel.Result) {
        val name = call.argument<String>("name")
        val url = call.argument<String>("url")
        val art = call.argument<String>("art")
        if (name == null || url == null || !MusicSongFiles.isName(name)) {
            return result.error("unsupported", "no song", null)
        }
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(MusicService.USER_AGENT)
            .setConnectTimeoutMs(10_000)
            .setReadTimeoutMs(20_000)
            .setAllowCrossProtocolRedirects(true)
        val pieces = HelperPieceDataSource.wrap(ctx, http)
        val saver = MusicSongSaver(folder(ctx)) { address -> MusicWebPiece(pieces.createDataSource(), address) }
        saving = saver
        worker.execute {
            val answer = try {
                val saved = saver.save(url, name)
                art?.let { cover(ctx, it) ?: saveCover(it, File(folder(ctx), "covers")) }
                Result.success(saved)
            } catch (e: Exception) {
                Result.failure(e)
            }
            main.post {
                if (saving === saver) saving = null
                answer.fold(
                    { result.success(mapOf("bytes" to it.bytes, "seconds" to it.seconds, "pieces" to it.pieces)) },
                    { e ->
                        val code = MusicSongSaver.codeOf(e, ctx.filesDir.usableSpace)
                        // Never the address: it holds this phone's own.
                        if (code != "cancelled") Log.w(TAG, "$name: $code (${e.javaClass.simpleName})")
                        result.error(code, (e as? MusicPieceRefused)?.status?.toString(), null)
                    },
                )
            }
        }
    }

    /** A cover that doesn't come leaves the song as it is: it shows the plain note. */
    private fun saveCover(url: String, folder: File) {
        if (!MusicCarArt.allowed(url)) return
        try {
            folder.mkdirs()
            MusicCarArt.download(url, File(folder, MusicSongFiles.coverName(url)))
        } catch (e: IOException) {
            Log.w(TAG, "cover not saved (${e.javaClass.simpleName})")
        }
    }

    // --- The network ---------------------------------------------------------------------------

    /**
     * `online` = Android reached the internet through it, `wifi` = Wi-Fi or a cable (a VPN carries
     * what is under it).
     */
    private fun network(ctx: Context): Map<String, Boolean> {
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        return describe(cm?.getNetworkCapabilities(cm.activeNetwork))
    }

    private fun describe(caps: NetworkCapabilities?): Map<String, Boolean> = mapOf(
        "online" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)),
        "wifi" to (caps != null && (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))),
    )

    private fun watchNetwork(ctx: Context) {
        if (watch != null) return
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        var last: Map<String, Boolean>? = null
        fun tell(now: Map<String, Boolean>) = main.post {
            if (now == last) return@post
            last = now
            channel?.invokeMethod("network", now)
        }
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                tell(describe(caps))
            }

            override fun onLost(network: Network) {
                tell(describe(null))
            }
        }
        try {
            cm.registerDefaultNetworkCallback(callback)
            watch = callback
        } catch (e: Exception) {
            Log.w(TAG, "network not watched: ${e.javaClass.simpleName}")
        }
    }
}

/** The kept songs' file names: the same rules as Dart's `MusicSongFiles`. */
object MusicSongFiles {
    private val NAME = Regex("^[0-9a-f]{2,64}$")
    private val SIZE = Regex("=w\\d+-h\\d+")

    fun isName(name: String) = NAME.matches(name)

    /** A cover's file, the same for every size asked of it. */
    fun coverName(url: String): String =
        MessageDigest.getInstance("SHA-256").digest(SIZE.replaceFirst(url, "").toByteArray())
            .joinToString("") { "%02x".format(Locale.ROOT, it) }
            .take(32) + ".jpg"
}

/** A song that can't be kept: not a plain list of pieces. */
class MusicSongUnsupported(why: String) : IOException(why)

/** The service said no ([status]) to a piece. */
class MusicPieceRefused(val status: Int) : IOException("HTTP $status")

private class MusicSaveCancelled : IOException("cancelled")

/** One address being read. */
interface MusicPiece : Closeable {
    /** Its length, -1 when the server didn't say. */
    val length: Long

    /** Bytes read into [buffer], -1 at the end. */
    fun read(buffer: ByteArray): Int
}

/** A piece over the player's own connection. */
@OptIn(UnstableApi::class)
private class MusicWebPiece(private val source: DataSource, address: String) : MusicPiece {
    override val length: Long = try {
        source.open(DataSpec(Uri.parse(address)))
    } catch (e: IOException) {
        try {
            source.close()
        } catch (_: IOException) {
        }
        throw (e as? HttpDataSource.InvalidResponseCodeException)?.let { MusicPieceRefused(it.responseCode) } ?: e
    }

    override fun read(buffer: ByteArray): Int {
        val n = source.read(buffer, 0, buffer.size)
        return if (n == C.RESULT_END_OF_INPUT) -1 else n
    }

    override fun close() = source.close()
}

/**
 * One song's sound (an HLS list of audio pieces) into one file, `<name>.aac`, with a small list
 * beside it, `<name>.m3u8`, that says where each piece starts: the player opens that list as it opens
 * the service's own, so a kept song seeks and ends exactly as when it streams.
 */
class MusicSongSaver(private val folder: File, private val open: (String) -> MusicPiece) {
    class Saved(val bytes: Long, val seconds: Double, val pieces: Int)

    @Volatile
    var cancelled = false

    fun save(playlist: String, name: String, waitMs: Long = 1500): Saved {
        val text = String(small(playlist, waitMs))
        val list = HlsList.parse(text)
        if (list.segments.isEmpty() || !list.ended || list.locked) throw MusicSongUnsupported("not a whole song")
        if (list.segments.any { it.map != null || it.file.length >= 0 }) throw MusicSongUnsupported("pieces in one file")
        folder.mkdirs()
        val part = File(folder, "$name.part")
        val base = URI(playlist)
        val pieces = mutableListOf<Pair<Long, Double>>()
        try {
            FileOutputStream(part).use { out ->
                for (segment in list.segments) {
                    val at = out.channel.position()
                    val bytes = again(waitMs, { out.channel.truncate(at) }) {
                        copy(addressOf(base, segment.file.uri), out, at)
                    }
                    if (bytes == 0L) throw IOException("empty piece")
                    pieces += bytes to segment.seconds
                }
                out.fd.sync()
            }
            val sound = File(folder, "$name.aac")
            if (!part.renameTo(sound)) throw IOException("not renamed")
            val index = File(folder, "$name.m3u8.part")
            index.writeText(listText(sound.name, pieces))
            if (!index.renameTo(File(folder, "$name.m3u8"))) throw IOException("not renamed")
            return Saved(sound.length(), pieces.sumOf { it.second }, pieces.size)
        } catch (e: Exception) {
            part.delete()
            throw e
        }
    }

    private fun addressOf(base: URI, piece: String) =
        if (piece.startsWith("https://") || piece.startsWith("http://")) piece else base.resolve(piece).toString()

    private fun small(address: String, waitMs: Long): ByteArray {
        val out = ByteArrayOutputStream()
        again(waitMs, { out.reset() }) {
            read(address) { buffer, n ->
                out.write(buffer, 0, n)
                if (out.size() > MAX_LIST) throw MusicSongUnsupported("list too long")
            }
        }
        return out.toByteArray()
    }

    private fun copy(address: String, out: FileOutputStream, before: Long): Long {
        var bytes = 0L
        read(address) { buffer, n ->
            out.write(buffer, 0, n)
            bytes += n
            if (before + bytes > MAX_SONG) throw MusicSongUnsupported("too long to keep")
        }
        return bytes
    }

    private fun read(address: String, take: (ByteArray, Int) -> Unit) {
        open(address).use { piece ->
            val buffer = ByteArray(32 * 1024)
            var total = 0L
            while (true) {
                if (cancelled) throw MusicSaveCancelled()
                val n = piece.read(buffer)
                if (n < 0) break
                take(buffer, n)
                total += n
            }
            if (piece.length >= 0 && total != piece.length) throw IOException("cut short")
        }
    }

    /** Three tries at a piece, unless the service said no: asking it again changes nothing. */
    private fun <T> again(waitMs: Long, reset: () -> Unit, block: () -> T): T {
        var tries = 0
        while (true) {
            if (cancelled) throw MusicSaveCancelled()
            try {
                return block()
            } catch (e: IOException) {
                val status = (e as? MusicPieceRefused)?.status
                if (e is MusicSaveCancelled || e is MusicSongUnsupported || (status != null && status < 500) || ++tries >= 3) {
                    throw e
                }
                reset()
                Thread.sleep(waitMs * tries)
            }
        }
    }

    companion object {
        private const val MAX_LIST = 8 * 1024 * 1024

        /** ~9 hours of sound. */
        private const val MAX_SONG = 512L * 1024 * 1024

        /** Under this the phone itself is in trouble. */
        const val MIN_FREE = 200L * 1024 * 1024

        /** The list the player opens: each piece's place in [file]. */
        fun listText(file: String, pieces: List<Pair<Long, Double>>): String = buildString {
            append("#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-PLAYLIST-TYPE:VOD\n")
            append("#EXT-X-TARGETDURATION:${Math.ceil(pieces.maxOf { it.second }).toInt().coerceAtLeast(1)}\n")
            var at = 0L
            for ((bytes, seconds) in pieces) {
                append("#EXTINF:${String.format(Locale.ROOT, "%.3f", seconds)},\n")
                append("#EXT-X-BYTERANGE:$bytes@$at\n$file\n")
                at += bytes
            }
            append("#EXT-X-ENDLIST\n")
        }

        /** What Dart is told: `cancelled`, `unsupported`, `http`, `space` or `network`. */
        fun codeOf(e: Throwable, free: Long): String = when {
            e is MusicSaveCancelled -> "cancelled"
            e is MusicSongUnsupported -> "unsupported"
            e is MusicPieceRefused -> "http"
            free < MIN_FREE -> "space"
            else -> "network"
        }
    }
}

/** The notification's and lock screen's cover: a kept song's own, so it is there without internet. */
@OptIn(UnstableApi::class)
class MusicCoverLoader(private val context: Context, private val stock: BitmapLoader) : BitmapLoader {
    override fun supportsMimeType(mimeType: String) = stock.supportsMimeType(mimeType)

    override fun decodeBitmap(data: ByteArray) = stock.decodeBitmap(data)

    override fun loadBitmap(uri: Uri) =
        stock.loadBitmap(MusicDownloads.cover(context, uri.toString())?.let(Uri::fromFile) ?: uri)
}
