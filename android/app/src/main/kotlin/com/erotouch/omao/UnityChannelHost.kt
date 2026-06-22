package com.erotouch.omao

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.ArrayDeque
import org.json.JSONArray
import org.json.JSONObject

/**
 * Flutter <-> native <-> Unity relay for Android.
 *
 * This host is responsible for:
 * - launching and dismissing the embedded Unity activity
 * - queueing outbound Flutter -> Unity JSON messages until Unity is visible
 * - exposing static entrypoints for Unity -> Flutter callbacks
 */
object UnityChannelHost {
    private const val tag = "UnityChannelHost"
    private const val nativeChannelName = "com.omao/native"
    private const val unityChannelName = "com.omao/unity"
    private const val unityRequestExitJson = """{"type":"requestExit","data":{}}"""

    private val mainHandler = Handler(Looper.getMainLooper())

    private var nativeChannel: MethodChannel? = null
    private var unityChannel: MethodChannel? = null
    private var hostActivityRef: WeakReference<Activity>? = null
    private var unityActivityRef: WeakReference<UnityPlayerHostActivity>? = null

    private var unityInitialized = false
    private var unityVisible = false
    private var lastFlutterMessageJson: String? = null

    private val pendingFlutterMessages = ArrayDeque<String>()
    private var flutterToUnityRelay: ((String) -> Unit)? = null

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        hostActivityRef = WeakReference(activity)
        attachChannels(messenger)
        Log.d(tag, "attach hostActivity=${activity.hashCode()}")
    }

    /**
     * Re-binds MethodChannels when MainActivity was recreated or channels were cleared
     * while the cached FlutterEngine is still alive.
     */
    fun ensureFlutterChannelAttached(): Boolean {
        if (unityChannel != null) {
            return true
        }

        var engine =
            FlutterEngineCache.getInstance().get(MainActivity.FLUTTER_ENGINE_ID)
        if (engine == null) {
            engine = OmaoApplication.ensureFlutterEngineCached()
        }
        if (engine == null) {
            Log.w(tag, "ensureFlutterChannelAttached: cached Flutter engine missing")
            return false
        }

        val hostActivity = hostActivityRef?.get()
        if (hostActivity != null) {
            attach(engine.dartExecutor.binaryMessenger, hostActivity)
        } else {
            Log.d(tag, "ensureFlutterChannelAttached: re-attaching without host activity ref")
            attachChannels(engine.dartExecutor.binaryMessenger)
        }

        val attached = unityChannel != null
        Log.d(tag, "ensureFlutterChannelAttached: attached=$attached")
        return attached
    }

    private fun attachChannels(messenger: BinaryMessenger) {
        nativeChannel = MethodChannel(messenger, nativeChannelName).apply {
            setMethodCallHandler(::handleNativeMethodCall)
        }
        unityChannel = MethodChannel(messenger, unityChannelName).apply {
            setMethodCallHandler(::handleUnityMethodCall)
        }
    }

    fun detach() {
        nativeChannel?.setMethodCallHandler(null)
        unityChannel?.setMethodCallHandler(null)
        nativeChannel = null
        unityChannel = null
        hostActivityRef = null
        flutterToUnityRelay = null
    }

    fun bindUnityActivity(
        activity: UnityPlayerHostActivity,
        relay: (String) -> Unit,
    ) {
        Log.d(tag, "bindUnityActivity activity=${activity.hashCode()}")
        unityActivityRef = WeakReference(activity)
        unityInitialized = true
        unityVisible = true
        flutterToUnityRelay = relay
        ensureFlutterChannelAttached()
    }

    fun onUnityActivityResumed(activity: UnityPlayerHostActivity) {
        Log.d(tag, "onUnityActivityResumed activity=${activity.hashCode()}")
        unityActivityRef = WeakReference(activity)
        unityInitialized = true
        unityVisible = true
        ensureFlutterChannelAttached()
        flushPendingFlutterMessages()
    }

    fun onUnityActivityPaused(activity: UnityPlayerHostActivity) {
        Log.d(tag, "onUnityActivityPaused activity=${activity.hashCode()}")
        val currentActivity = unityActivityRef?.get()
        if (currentActivity === activity) {
            unityVisible = false
        }
    }

    fun onUnityActivityDestroyed(activity: UnityPlayerHostActivity) {
        Log.d(tag, "onUnityActivityDestroyed activity=${activity.hashCode()}")
        val currentActivity = unityActivityRef?.get()
        if (currentActivity === activity) {
            unityActivityRef = null
            flutterToUnityRelay = null
            unityVisible = false
        }
    }

    fun notifyUnityExitRequested() {
        Log.d(tag, "notifyUnityExitRequested")
        requestReturnToFlutter()
        dispatchUnityMessage(unityRequestExitJson)
    }

    @JvmStatic
    fun dispatchUnityMessage(json: String) {
        forwardUnityMessage(json)
    }

    @JvmStatic
    fun bridgeMessage(json: String) {
        forwardUnityMessage(json)
    }

    @JvmStatic
    fun dispatchMessage(json: String) {
        forwardUnityMessage(json)
    }

    @JvmStatic
    fun sendEventMessage(json: String) {
        forwardUnityMessage(json)
    }

    @JvmStatic
    fun onUnityMessage(json: String) {
        Log.d(tag, "onUnityMessage type=${messageType(json)} json=$json")
        if (isRequestExitMessage(json)) {
            requestReturnToFlutter()
        }
        forwardUnityMessage(json)
    }

    fun getLastFlutterMessageJson(): String? = lastFlutterMessageJson

    private fun handleNativeMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "switchToUnity" -> launchUnity(result)
            "switchToFlutter" -> dismissUnity(result)
            "initUnityEngine" -> initUnityEngine(result)
            "destroyUnityEngine" -> destroyUnity(result)
            else -> result.notImplemented()
        }
    }

    private fun handleUnityMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sendToUnity" -> {
                val json = call.arguments.toJsonString()
                if (json == null) {
                    result.error(
                        "invalid_arguments",
                        "sendToUnity expects a JSON string or JSON-compatible map/list",
                        null,
                    )
                    return
                }

                lastFlutterMessageJson = json
                pendingFlutterMessages.addLast(json)
                flushPendingFlutterMessages()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun launchUnity(result: MethodChannel.Result) {
        val hostActivity = hostActivityRef?.get()
        if (hostActivity == null) {
            result.error(
                "missing_host_activity",
                "Unity host activity is unavailable.",
                null,
            )
            return
        }

        mainHandler.post {
            try {
                ensureFlutterChannelAttached()
                Log.d(tag, "launchUnity")
                val intent = Intent(hostActivity, UnityPlayerHostActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
                hostActivity.startActivity(intent)
                unityVisible = true
                result.success(null)
            } catch (error: Throwable) {
                Log.e(tag, "Failed to launch Unity activity", error)
                result.error(
                    "launch_unity_failed",
                    error.message,
                    null,
                )
            }
        }
    }

    private fun dismissUnity(result: MethodChannel.Result) {
        mainHandler.post {
            Log.d(tag, "dismissUnity")
            requestReturnToFlutter()
            result.success(null)
        }
    }

    private fun initUnityEngine(result: MethodChannel.Result) {
        unityInitialized = true
        result.success(null)
    }

    private fun destroyUnity(result: MethodChannel.Result) {
        mainHandler.post {
            Log.d(tag, "destroyUnity")
            unityInitialized = false
            unityVisible = false
            flutterToUnityRelay = null
            unityActivityRef?.get()?.destroyUnityAndFinish()
            unityActivityRef = null
            pendingFlutterMessages.clear()
            result.success(null)
        }
    }

    private fun setFlutterToUnityRelay(relay: ((String) -> Unit)?) {
        flutterToUnityRelay = relay
        flushPendingFlutterMessages()
    }

    private fun flushPendingFlutterMessages() {
        if (!unityVisible) {
            Log.d(
                tag,
                "flushPendingFlutterMessages deferred visible=false pending=${pendingFlutterMessages.size}",
            )
            return
        }
        val relay = flutterToUnityRelay ?: return
        while (pendingFlutterMessages.isNotEmpty()) {
            val nextMessage = pendingFlutterMessages.first()
            try {
                relay(nextMessage)
                pendingFlutterMessages.removeFirst()
            } catch (error: Throwable) {
                Log.e(tag, "Failed to relay Flutter message into Unity", error)
                return
            }
        }
    }

    private fun requestReturnToFlutter() {
        mainHandler.post {
            val activity = unityActivityRef?.get()
            Log.d(
                tag,
                "requestReturnToFlutter activity=${activity?.hashCode()} visible=$unityVisible",
            )
            unityVisible = false
            activity?.returnToFlutter()
        }
    }

    private fun forwardUnityMessage(json: String) {
        mainHandler.post {
            if (!ensureFlutterChannelAttached()) {
                Log.w(tag, "Dropped Unity message because Flutter channel is not attached")
                return@post
            }
            val channel = unityChannel ?: return@post
            Log.d(tag, "forwardUnityMessage type=${messageType(json)}")
            channel.invokeMethod("onUnityMessage", json)
        }
    }

    private fun isRequestExitMessage(json: String): Boolean {
        return messageType(json) == "requestExit"
    }

    private fun messageType(json: String): String? {
        return try {
            JSONObject(json).optString("type")
        } catch (_: Throwable) {
            null
        }
    }

    private fun Any?.toJsonString(): String? {
        return when (this) {
            null -> null
            is String -> this
            is Map<*, *> -> mapToJson(this).toString()
            is List<*> -> listToJson(this).toString()
            else -> null
        }
    }

    private fun mapToJson(map: Map<*, *>): JSONObject {
        val json = JSONObject()
        for ((key, value) in map) {
            json.put(key?.toString() ?: continue, wrapJsonValue(value))
        }
        return json
    }

    private fun listToJson(list: List<*>): JSONArray {
        val json = JSONArray()
        list.forEach { value -> json.put(wrapJsonValue(value)) }
        return json
    }

    private fun wrapJsonValue(value: Any?): Any? {
        return when (value) {
            null,
            is Boolean,
            is Int,
            is Long,
            is Double,
            is String -> value
            is Float -> value.toDouble()
            is Map<*, *> -> mapToJson(value)
            is List<*> -> listToJson(value)
            else -> value.toString()
        }
    }
}
