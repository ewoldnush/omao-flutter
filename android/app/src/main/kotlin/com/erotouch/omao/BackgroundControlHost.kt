package com.erotouch.omao

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Flutter 与 Android 后台设备控制（悬浮窗）的 MethodChannel Host。
 */
object BackgroundControlHost : MethodChannel.MethodCallHandler {
    private const val tag = "BackgroundControlHost"
    private const val channelName = "com.omao/background_control"

    private var channel: MethodChannel? = null
    private var activityRef: WeakReference<Activity>? = null

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        activityRef = WeakReference(activity)
        FloatingControlManager.init(activity.applicationContext)
        if (channel == null) {
            channel = MethodChannel(messenger, channelName).also {
                it.setMethodCallHandler(this)
            }
        }
        if (BuildConfig.DEBUG) Log.d(tag, "attach")
    }

    fun setActivity(activity: Activity) {
        activityRef = WeakReference(activity)
    }

    fun onHostResume() {
        val activity = activityRef?.get()
        val context = activity?.applicationContext ?: return
        if (isOverlayPermissionGranted(context)) {
            ensureChannel()?.invokeMethod("onOverlayPermissionGranted", null)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = activityRef?.get()
        val context = activity?.applicationContext ?: run {
            result.error("NO_CONTEXT", "Activity unavailable", null)
            return
        }

        when (call.method) {
            "isOverlayPermissionGranted" -> {
                val granted = isOverlayPermissionGranted(context)
                if (BuildConfig.DEBUG) Log.d(tag, "isOverlayPermissionGranted=$granted")
                result.success(granted)
            }
            "openOverlayPermissionSettings" -> {
                openOverlayPermissionSettings(activity, context)
                result.success(null)
            }
            "showFloatingWindow" -> {
                val shown = FloatingControlManager.showFloatingWindow(
                    call.argument<Int>("sessionGeneration"),
                )
                result.success(shown)
            }
            "hideFloatingWindow" -> {
                FloatingControlManager.hideFloatingWindow()
                result.success(null)
            }
            "invalidateSession" -> {
                call.argument<Int>("sessionGeneration")?.let {
                    FloatingControlManager.invalidateSession(it)
                }
                result.success(null)
            }
            "moveAppToBackground" -> {
                if (!FloatingControlManager.canMoveAppToBackground(
                        call.argument<Int>("sessionGeneration"),
                    )) {
                    result.success(null)
                    return
                }
                val homeIntent = Intent(Intent.ACTION_MAIN).apply {
                    addCategory(Intent.CATEGORY_HOME)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
                context.startActivity(homeIntent)
                result.success(null)
            }
            "syncFloatingUi" -> {
                val sessionGeneration = call.argument<Int>("sessionGeneration")
                val swingStatus = call.argument<String>("swingStatus") ?: "摇摆 关"
                val vibrationStatus = call.argument<String>("vibrationStatus") ?: "震动 关"
                val isConnected = call.argument<Boolean>("isConnected") ?: false
                val synced = FloatingControlManager.syncFloatingUi(
                    sessionGeneration,
                    swingStatus,
                    vibrationStatus,
                    isConnected,
                )
                result.success(synced)
            }
            else -> result.notImplemented()
        }
    }

    fun notifyChannelLevel(channel: String, intensity: Int) {
        ensureChannel()?.invokeMethod(
            "onChannelLevelChanged",
            mapOf(
                "channel" to channel,
                "intensity" to intensity,
                "sessionGeneration" to FloatingControlManager.currentSessionGeneration(),
            ),
        )
    }

    fun notifyOpenAppFromFloating() {
        if (!FloatingControlManager.canOpenAppFromFloating()) {
            return
        }
        val activity = activityRef?.get()
        activity?.let {
            val intent = Intent(it, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            it.startActivity(intent)
        }
        ensureChannel()?.invokeMethod(
            "onOpenAppFromFloating",
            mapOf("sessionGeneration" to FloatingControlManager.currentSessionGeneration()),
        )
    }

    private fun ensureChannel(): MethodChannel? {
        if (channel != null) {
            return channel
        }
        val engine =
            FlutterEngineCache.getInstance().get(MainActivity.FLUTTER_ENGINE_ID)
                ?: OmaoApplication.ensureFlutterEngineCached()
        val activity = activityRef?.get() ?: return null
        if (engine == null) {
            Log.w(tag, "ensureChannel: Flutter engine missing")
            return null
        }
        attach(engine.dartExecutor.binaryMessenger, activity)
        return channel
    }

    internal fun isOverlayPermissionGranted(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return true
        }
        return Settings.canDrawOverlays(context)
    }

    private fun openOverlayPermissionSettings(activity: Activity?, context: Context) {
        val intent =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${context.packageName}"),
                )
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:${context.packageName}")
                }
            }
        if (activity != null) {
            activity.startActivity(intent)
        } else {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
        }
    }
}
