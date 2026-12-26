package com.nox.nox_iptv

import android.content.Context
import io.flutter.plugins.videoplayer.GrowingRecording
import java.io.RandomAccessFile

/**
 * What the player needs to watch a recording that is still being written
 * ([GrowingRecording] in the vendored player): its file, on the device or in
 * the network folder, and whether [RecorderService] still writes it.
 */
class RecordingFiles(private val context: Context) : GrowingRecording.Source {
    override fun isRecording(path: String): Boolean =
        RecorderService.active.values.any { it.target.path == path }

    override fun open(path: String): GrowingRecording.OpenFile =
        if (NetworkFolder.isSmb(path)) Network(NetworkFolder.reader(context, path)) else Local(path)

    private class Local(path: String) : GrowingRecording.OpenFile {
        private val file = RandomAccessFile(path, "r")

        override fun length(): Long = file.length()

        // The player and the length reader share it: a place and a read belong together.
        @Synchronized
        override fun read(position: Long, buffer: ByteArray, offset: Int, length: Int): Int {
            file.seek(position)
            return file.read(buffer, offset, length)
        }

        override fun close() = file.close()
    }

    private class Network(private val file: NetworkFolder.Reader) : GrowingRecording.OpenFile {
        override fun length(): Long = file.length()

        override fun read(position: Long, buffer: ByteArray, offset: Int, length: Int): Int =
            file.read(position, buffer, offset, length)

        override fun close() = file.close()
    }
}
