package com.erotouch.omao

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/** Exposes only allowlisted, non-unique Android ROM metadata to Flutter. */
object RiskDeviceMetadataHost {
    private const val channelName = "com.omao/risk_device_metadata"
    private const val processTimeoutMillis = 100L

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, channelName).setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "getRiskDeviceMetadata") {
            result.notImplemented()
            return
        }
        thread(name = "risk-device-metadata") {
            val hyperOs = systemProperty("ro.mi.os.version.name")
            val hyperOsVersion = systemProperty("ro.mi.os.version.incremental")
            val miui = systemProperty("ro.miui.ui.version.name")
            val emui = systemProperty("ro.build.version.emui")
            val colorOs = systemProperty("ro.build.version.opporom")
            val vivoOs = systemProperty("ro.vivo.os.version")
            val payload = when {
                !hyperOs.isNullOrBlank() -> mapOf("mfrOs" to "HyperOS", "mfrOsVersion" to (hyperOsVersion ?: hyperOs))
                !miui.isNullOrBlank() -> mapOf("mfrOs" to "MIUI", "mfrOsVersion" to miui)
                !emui.isNullOrBlank() -> mapOf("mfrOs" to "EMUI", "mfrOsVersion" to emui)
                !colorOs.isNullOrBlank() -> mapOf("mfrOs" to "ColorOS", "mfrOsVersion" to colorOs)
                !vivoOs.isNullOrBlank() -> mapOf("mfrOs" to "vivo OS", "mfrOsVersion" to vivoOs)
                else -> emptyMap<String, String>()
            }
            result.success(payload)
        }
    }

    private fun systemProperty(name: String): String? = runCatching {
        val process = ProcessBuilder("/system/bin/getprop", name).start()
        if (!waitFor(process, processTimeoutMillis)) {
            process.destroyForcibly()
            return@runCatching null
        }
        process.inputStream
            .bufferedReader()
            .use { it.readLine()?.trim()?.takeIf(String::isNotEmpty) }
    }.getOrNull()

    /** Avoids API-level-dependent Process.waitFor(timeout) calls. */
    private fun waitFor(process: Process, timeoutMillis: Long): Boolean {
        val deadline = System.nanoTime() + timeoutMillis * 1_000_000
        while (true) {
            try {
                process.exitValue()
                return true
            } catch (_: IllegalThreadStateException) {
                if (System.nanoTime() >= deadline) return false
                try {
                    Thread.sleep(5)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return false
                }
            }
        }
    }
}
