package com.erotouch.omao

import android.app.Activity
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

/**
 * 将文件保存到公共 Downloads/omao 目录（通过 MediaStore API），
 * 使其对系统文件管理器和第三方 app 可见。
 */
object MediaStoreHost : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "com.omao/media_store"
    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        this.activity = activity
        channel = MethodChannel(messenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "saveToDownloads" -> {
                val sourcePath = call.argument<String>("sourcePath")
                val fileName = call.argument<String>("fileName")
                val mimeType = call.argument<String>("mimeType") ?: "application/zip"
                if (sourcePath == null || fileName == null) {
                    result.error("INVALID_ARGS", "sourcePath and fileName required", null)
                    return
                }
                try {
                    val savedPath = saveToDownloads(sourcePath, fileName, mimeType)
                    result.success(savedPath)
                } catch (e: Exception) {
                    result.error("SAVE_FAILED", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun saveToDownloads(sourcePath: String, fileName: String, mimeType: String): String {
        val resolver = activity?.contentResolver
            ?: throw Exception("Activity not available")

        val contentValues = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, mimeType)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/omao")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
        }

        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, contentValues)
            ?: throw Exception("Failed to create MediaStore entry")

        try {
            resolver.openOutputStream(uri)?.use { outputStream ->
                FileInputStream(File(sourcePath)).use { inputStream ->
                    inputStream.copyTo(outputStream, bufferSize = 65536)
                }
            } ?: throw Exception("Failed to open output stream")

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                contentValues.clear()
                contentValues.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, contentValues, null, null)
            }

            val downloadsDir = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS
            )
            return "${downloadsDir.absolutePath}/omao/$fileName"
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }
}
