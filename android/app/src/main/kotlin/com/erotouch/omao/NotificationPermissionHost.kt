package com.erotouch.omao

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/** Flutter 与 Android 通知权限及通知设置页的桥接。 */
object NotificationPermissionHost : MethodChannel.MethodCallHandler {
    private const val channelName = "com.omao/notification_permission"
    private const val mediaChannelId = "com.omao.audio"

    private var channel: MethodChannel? = null
    private var activityRef: WeakReference<Activity>? = null
    private var awaitingSettingsReturn = false

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        activityRef = WeakReference(activity)
        if (channel == null) {
            channel = MethodChannel(messenger, channelName).also {
                it.setMethodCallHandler(this)
            }
        }
    }

    fun setActivity(activity: Activity) {
        activityRef = WeakReference(activity)
    }

    fun onHostResume() {
        if (!awaitingSettingsReturn) return
        awaitingSettingsReturn = false
        channel?.invokeMethod("onNotificationSettingsReturned", null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = activityRef?.get()
        val context = activity?.applicationContext
        if (context == null) {
            result.error("NO_CONTEXT", "Activity unavailable", null)
            return
        }

        when (call.method) {
            "getNotificationStatus" -> result.success(getNotificationStatus(context))
            "openNotificationSettings" -> {
                openNotificationSettings(activity, context)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun getNotificationStatus(context: Context): Map<String, Any> {
        val appEnabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
        val permissionGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val channel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.getSystemService(android.app.NotificationManager::class.java)
                ?.getNotificationChannel(mediaChannelId)
        } else {
            null
        }
        val channelEnabled = channel == null || channel.importance !=
            android.app.NotificationManager.IMPORTANCE_NONE

        return mapOf(
            "appNotificationsEnabled" to appEnabled,
            "notificationPermissionGranted" to permissionGranted,
            "mediaChannelEnabled" to channelEnabled,
            "enabled" to (appEnabled && permissionGranted && channelEnabled),
        )
    }

    private fun openNotificationSettings(activity: Activity, context: Context) {
        awaitingSettingsReturn = true
        val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            putExtra("android.provider.extra.CHANNEL_ID", mediaChannelId)
        }
        try {
            activity.startActivity(intent)
        } catch (_: android.content.ActivityNotFoundException) {
            activity.startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:${context.packageName}")
                },
            )
        }
    }
}
