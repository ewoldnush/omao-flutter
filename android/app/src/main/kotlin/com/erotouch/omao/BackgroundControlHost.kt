package com.erotouch.omao

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.util.Log
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityManager.AccessibilityStateChangeListener
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Flutter 与 Android 后台设备控制（无障碍悬浮框）的 MethodChannel Host。
 */
object BackgroundControlHost : MethodChannel.MethodCallHandler {
    private const val tag = "BackgroundControlHost"
    private const val channelName = "com.omao/background_control"

    private var channel: MethodChannel? = null
    private var activityRef: WeakReference<Activity>? = null
    private var accessibilityListener: AccessibilityStateChangeListener? = null

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        activityRef = WeakReference(activity)
        if (channel == null) {
            channel = MethodChannel(messenger, channelName).also {
                it.setMethodCallHandler(this)
            }
        }
        registerAccessibilityListener(activity.applicationContext)
        Log.d(tag, "attach")
    }

    fun setActivity(activity: Activity) {
        activityRef = WeakReference(activity)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = activityRef?.get()
        val context = activity?.applicationContext ?: run {
            result.error("NO_CONTEXT", "Activity unavailable", null)
            return
        }

        when (call.method) {
            "isAccessibilityEnabled" -> {
                val enabled = isAccessibilityServiceEnabled(context)
                Log.d(tag, "isAccessibilityEnabled=$enabled")
                result.success(enabled)
            }
            "openAccessibilitySettings" -> {
                val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                if (activity != null) {
                    activity.startActivity(intent)
                } else {
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(intent)
                }
                result.success(null)
            }
            "showFloatingWindow" -> {
                FloatingControlManager.showFloatingWindow()
                result.success(null)
            }
            "hideFloatingWindow" -> {
                FloatingControlManager.hideFloatingWindow()
                result.success(null)
            }
            "moveAppToBackground" -> {
                // 需求：调用系统 Home 进入后台。
                val homeIntent = Intent(Intent.ACTION_MAIN).apply {
                    addCategory(Intent.CATEGORY_HOME)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
                context.startActivity(homeIntent)
                result.success(null)
            }
            "syncFloatingUi" -> {
                val swingStatus = call.argument<String>("swingStatus") ?: "摇摆 关"
                val vibrationStatus = call.argument<String>("vibrationStatus") ?: "震动 关"
                val isConnected = call.argument<Boolean>("isConnected") ?: false
                FloatingControlManager.syncFloatingUi(
                    swingStatus,
                    vibrationStatus,
                    isConnected,
                )
                result.success(null)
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
            ),
        )
    }

    fun notifyOpenAppFromFloating() {
        val activity = activityRef?.get()
        activity?.let {
            val intent = Intent(it, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            it.startActivity(intent)
        }
        ensureChannel()?.invokeMethod("onOpenAppFromFloating", null)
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

    /**
     * 检查本应用 [FloatingAccessibilityService] 是否已开启。
     */
    internal fun isAccessibilityServiceEnabled(context: Context): Boolean {
        val expected = ComponentName(context, FloatingAccessibilityService::class.java)

        val enabledServices = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        )
        if (!enabledServices.isNullOrBlank()) {
            val matchedInSettings = enabledServices.split(':').any { entry ->
                val component = ComponentName.unflattenFromString(entry.trim())
                component != null && component == expected
            }
            if (matchedInSettings) {
                return true
            }
        }

        val accessibilityManager =
            context.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
        return accessibilityManager
            .getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            .any { serviceInfo ->
                val component = ComponentName(
                    serviceInfo.resolveInfo.serviceInfo.packageName,
                    serviceInfo.resolveInfo.serviceInfo.name,
                )
                component == expected
            }
    }

    private fun registerAccessibilityListener(context: Context) {
        if (accessibilityListener != null) {
            return
        }
        val accessibilityManager =
            context.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
        val listener = AccessibilityStateChangeListener {
            val enabled = isAccessibilityServiceEnabled(context)
            Log.d(tag, "accessibility state changed, enabled=$enabled")
            if (enabled) {
                ensureChannel()?.invokeMethod("onAccessibilityGranted", null)
            }
        }
        accessibilityListener = listener
        accessibilityManager.addAccessibilityStateChangeListener(listener)
    }
}
