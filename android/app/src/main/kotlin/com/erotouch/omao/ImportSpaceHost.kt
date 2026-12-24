package com.erotouch.omao

import android.os.StatFs
import android.system.Os
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Isolated capacity probe for the import budget; it never creates files. */
object ImportSpaceHost {
    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.omao/import_space").setMethodCallHandler { call, result ->
            if (call.method != "observeDirectory") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            try {
                require(!path.isNullOrEmpty())
                val directory = File(path).canonicalFile
                require(directory.isDirectory)
                val device = Os.stat(directory.path).st_dev
                val stat = StatFs(directory.path)
                val blocks = stat.availableBlocksLong
                val blockSize = stat.blockSizeLong
                require(blocks >= 0 && blockSize > 0 && blocks <= Long.MAX_VALUE / blockSize)
                val available = blocks * blockSize
                result.success(mapOf("volumeKey" to "android:$device", "availableBytes" to available))
            } catch (e: Exception) {
                result.error("spaceUnavailable", "Cannot verify directory capacity", null)
            }
        }
    }
}
