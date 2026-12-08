package com.erotouch.omao

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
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
    private var appContext: Context? = null
    internal val multiProductSession = BackgroundControlSession()
    private val mainHandler = Handler(Looper.getMainLooper())
    private data class PendingBackground(
        val identity: BackgroundControlSession.Identity,
        val result: MethodChannel.Result,
        val timeout: Runnable,
        var backgroundObserved: Boolean = false,
    )
    private var pendingBackground: PendingBackground? = null
    private val processVisibility = BackgroundControlProcessVisibility()
    private var multiWindow: MultiProductFloatingWindow? = null
    private var windowCheck: Runnable? = null

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        activityRef = WeakReference(activity)
        appContext = activity.applicationContext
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
        if ((call.arguments as? Map<*, *>)?.containsKey("activationGeneration") == true) {
            when (call.method) {
                "moveAppToBackground" -> moveMultiProductToBackground(call, result)
                "showFloatingWindow", "syncFloatingUi" -> {
                    val snapshot = try { BackgroundControlSnapshot.parse(call.arguments) }
                    catch (_: IllegalArgumentException) {
                        val window = multiWindow
                        val args = call.arguments as? Map<*, *>
                        if (call.method == "syncFloatingUi" && window != null &&
                            args?.get("sessionGeneration") == window.identity.session &&
                            args?.get("activationGeneration") == window.identity.activation
                        ) invalidateMultiProductWindow(window, "windowOperationFailed")
                        result.error("INVALID_SNAPSHOT", "Invalid multi-product snapshot", null)
                        return
                    }
                    if (call.method == "showFloatingWindow") showMultiProduct(snapshot, result)
                    else syncMultiProduct(snapshot, result)
                }
                "hideFloatingWindow" -> hideMultiProduct(call, result)
                else -> result.notImplemented()
            }
            return
        }
        val activity = activityRef?.get()
        val context = appContext ?: run {
            result.error("NO_CONTEXT", "Application context unavailable", null)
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
            "invalidateSession" -> {
                val generation = call.argument<Int>("sessionGeneration")
                if (generation == null || generation < 0) {
                    result.error("INVALID_IDENTITY", "Invalid account generation", null)
                    return
                }
                multiProductSession.invalidate(generation)
                cancelPendingBackground(generation)
                val window = multiWindow
                if (window != null && window.identity.session <= generation) {
                    if (!removeMultiProductWindow(window)) {
                        result.error("WINDOW_CLEANUP_FAILED", "Unable to remove overlay", null)
                        return
                    }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun showMultiProduct(snapshot: BackgroundControlSnapshot, result: MethodChannel.Result) {
        val context = appContext
        val identity = BackgroundControlSession.Identity(snapshot.sessionGeneration, snapshot.activationGeneration)
        if (context == null || !isOverlayPermissionGranted(context)) {
            result.success(false)
            return
        }
        val existing = multiWindow
        if (existing != null) {
            if (existing.identity != identity || !multiProductSession.isAttached(identity)) {
                result.success(false)
                return
            }
            syncMultiProduct(snapshot, result)
            return
        }
        if (!multiProductSession.beginShow(identity)) {
            result.success(false)
            return
        }
        val window = MultiProductFloatingWindow(
            context,
            snapshot,
            { current, product, channel, complete, failed ->
                notifyChannelLevel(current, product, channel, failed, complete)
            },
            { openAppFromMultiProduct(identity) },
            { multiWindow?.takeIf { it.identity == identity }?.let { invalidateMultiProductWindow(it, "windowOperationFailed") } },
            { multiWindow?.takeIf { it.identity == identity }?.let { invalidateMultiProductWindow(it, "windowDetached") } },
            { canInteractWithMultiProduct(identity) },
        )
        multiWindow = window
        try {
            window.show { attached ->
                if (multiWindow !== window) {
                    result.success(false)
                } else if (attached && isOverlayPermissionGranted(context) && multiProductSession.attached(identity)) {
                    scheduleWindowCheck(window)
                    if (processVisibility.isForeground == false) {
                        sendVisibility(identity, false)
                    }
                    result.success(true)
                } else {
                    multiProductSession.beginClose(identity)
                    removeMultiProductWindow(window)
                    result.success(false)
                }
            }
        } catch (_: Exception) {
            multiProductSession.beginClose(identity)
            removeMultiProductWindow(window)
            result.success(false)
        }
    }

    private fun syncMultiProduct(snapshot: BackgroundControlSnapshot, result: MethodChannel.Result) {
        val identity = BackgroundControlSession.Identity(snapshot.sessionGeneration, snapshot.activationGeneration)
        val window = multiWindow
        val context = appContext
        if (window == null || window.identity != identity || !multiProductSession.isAttached(identity)) {
            result.error("WINDOW_UNAVAILABLE", "Overlay is not available", null)
            return
        }
        if (context == null || !isOverlayPermissionGranted(context) || !window.attached) {
            invalidateMultiProductWindow(window, if (context == null || !isOverlayPermissionGranted(context)) "permissionRevoked" else "windowDetached")
            result.error("WINDOW_UNAVAILABLE", "Overlay is not available", null)
            return
        }
        try {
            multiProductSession.retainConnections(snapshot)
            window.sync(snapshot)
            result.success(true)
        } catch (_: Exception) {
            invalidateMultiProductWindow(window, "windowOperationFailed")
            result.error("WINDOW_SYNC_FAILED", "Unable to update overlay", null)
        }
    }

    private fun hideMultiProduct(call: MethodCall, result: MethodChannel.Result) {
        val session = call.argument<Int>("sessionGeneration")
        val activation = call.argument<Int>("activationGeneration")
        if (session == null || session < 0 || activation == null || activation <= 0) {
            result.error("INVALID_IDENTITY", "Invalid window identity", null)
            return
        }
        val identity = BackgroundControlSession.Identity(session, activation)
        val window = multiWindow
        if (window == null) {
            multiProductSession.closeBeforeShow(identity)
            cancelPendingBackground(session, activation)
            result.success(null)
            return
        }
        if (window.identity != identity || !multiProductSession.beginClose(identity)) {
            result.error("STALE_WINDOW", "Window identity does not match", null)
            return
        }
        if (removeMultiProductWindow(window)) result.success(null)
        else result.error("WINDOW_CLEANUP_FAILED", "Unable to remove overlay", null)
    }

    private fun removeMultiProductWindow(window: MultiProductFloatingWindow): Boolean {
        windowCheck?.let(mainHandler::removeCallbacks)
        windowCheck = null
        cancelPendingBackground(window.identity.session, window.identity.activation)
        multiProductSession.beginClose(window.identity)
        return try {
            window.destroy()
            if (!multiProductSession.closed(window.identity)) return false
            if (multiWindow === window) multiWindow = null
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun scheduleWindowCheck(window: MultiProductFloatingWindow) {
        windowCheck?.let(mainHandler::removeCallbacks)
        val check = object : Runnable {
            override fun run() {
                if (multiWindow !== window || !multiProductSession.isAttached(window.identity)) return
                val context = appContext
                when {
                    context == null || !isOverlayPermissionGranted(context) -> invalidateMultiProductWindow(window, "permissionRevoked")
                    !window.attached -> invalidateMultiProductWindow(window, "windowDetached")
                    else -> mainHandler.postDelayed(this, 2_000)
                }
            }
        }
        windowCheck = check
        mainHandler.postDelayed(check, 2_000)
    }

    private fun invalidateMultiProductWindow(window: MultiProductFloatingWindow, reason: String) {
        invalidateBackgroundControl(
            session = multiProductSession,
            identity = window.identity,
            cancelPending = { cancelPendingBackground(window.identity.session, window.identity.activation) },
            disable = { window.disable() },
            notify = {
                ensureChannel()?.invokeMethod("onFloatingWindowInvalidated", mapOf(
                    "sessionGeneration" to window.identity.session,
                    "activationGeneration" to window.identity.activation,
                    "reason" to reason,
                ))
            },
        )
    }

    private fun canInteractWithMultiProduct(identity: BackgroundControlSession.Identity): Boolean {
        val window = multiWindow ?: return false
        if (window.identity != identity || !multiProductSession.isAttached(identity)) return false
        val context = appContext
        if (context == null || !isOverlayPermissionGranted(context)) {
            invalidateMultiProductWindow(window, "permissionRevoked")
            return false
        }
        if (!window.attached) {
            invalidateMultiProductWindow(window, "windowDetached")
            return false
        }
        return true
    }

    private fun openAppFromMultiProduct(identity: BackgroundControlSession.Identity) {
        val context = appContext ?: return
        val window = multiWindow ?: return
        if (!multiProductSession.isAttached(identity)) return
        if (!isOverlayPermissionGranted(context) || !window.attached) {
            invalidateMultiProductWindow(window, if (!isOverlayPermissionGranted(context)) "permissionRevoked" else "windowDetached")
            return
        }
        val intent = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        try {
            context.startActivity(intent)
        } catch (_: Exception) {
            invalidateMultiProductWindow(window, "windowOperationFailed")
            return
        }
        ensureChannel()?.invokeMethod("onOpenAppFromFloating", mapOf(
            "sessionGeneration" to identity.session,
            "activationGeneration" to identity.activation,
        ))
    }

    /** Reports app-wide lifecycle facts, not individual Activity pause events. */
    fun onProcessVisibilityChanged(foreground: Boolean) {
        processVisibility.update(foreground)
        val identity = multiProductSession.activeIdentity() ?: return
        val pending = pendingBackground
        if (!foreground && pending != null && pending.identity == identity) {
            deliverBackground(pending)
            return
        }
        sendVisibility(identity, foreground)
        if (foreground && pending != null && pending.identity == identity && pending.backgroundObserved) {
            cancelPendingBackground(identity.session, identity.activation)
        }
    }

    private fun visibilityArguments(identity: BackgroundControlSession.Identity, foreground: Boolean): Map<String, Any> =
        mapOf(
            "sessionGeneration" to identity.session,
            "activationGeneration" to identity.activation,
            "visibility" to if (foreground) "foreground" else "background",
        )

    private fun sendVisibility(identity: BackgroundControlSession.Identity, foreground: Boolean) {
        ensureChannel()?.invokeMethod("onFloatingHostVisibilityChanged", visibilityArguments(identity, foreground))
    }

    /** Complete the command only after Flutter has received this exact background fact. */
    private fun deliverBackground(pending: PendingBackground) {
        if (pendingBackground !== pending || pending.backgroundObserved) return
        pending.backgroundObserved = true
        val target = ensureChannel()
        if (target == null) {
            finishBackground(pending, false)
            return
        }
        target.invokeMethod("onFloatingHostVisibilityChanged", visibilityArguments(pending.identity, false),
            object : MethodChannel.Result {
                override fun success(result: Any?) { finishBackground(pending, result == true) }
                override fun error(code: String, message: String?, details: Any?) { finishBackground(pending, false) }
                override fun notImplemented() { finishBackground(pending, false) }
            },
        )
    }

    private fun finishBackground(pending: PendingBackground, delivered: Boolean) {
        if (pendingBackground !== pending) return
        pendingBackground = null
        mainHandler.removeCallbacks(pending.timeout)
        if (delivered && processVisibility.isForeground == false && multiProductSession.isAttached(pending.identity)) {
            pending.result.success(null)
        } else {
            pending.result.error("BACKGROUND_CANCELLED", "Background transition was not confirmed", null)
        }
    }

    private fun moveMultiProductToBackground(call: MethodCall, result: MethodChannel.Result) {
        val session = call.argument<Int>("sessionGeneration")
        val activation = call.argument<Int>("activationGeneration")
        if (session == null || activation == null) {
            result.error("INVALID_IDENTITY", "Missing window identity", null)
            return
        }
        val identity = BackgroundControlSession.Identity(session, activation)
        val context = appContext
        val activity = activityRef?.get()
        if (context == null || !isOverlayPermissionGranted(context) ||
            !multiProductSession.isAttached(identity) || pendingBackground != null
        ) {
            result.error("BACKGROUND_UNAVAILABLE", "Window is not ready", null)
            return
        }
        lateinit var timeout: Runnable
        timeout = Runnable {
            val pending = pendingBackground ?: return@Runnable
            if (pending.timeout !== timeout) return@Runnable
            pendingBackground = null
            pending.result.error("BACKGROUND_TIMEOUT", "Application did not enter background", null)
        }
        pendingBackground = PendingBackground(identity, result, timeout)
        mainHandler.postDelayed(timeout, 5_000)
        try {
            if (!multiProductSession.isAttached(identity)) throw IllegalStateException("Window closed")
            if (processVisibility.isForeground == false) {
                deliverBackground(pendingBackground!!)
                return
            }
            if (activity == null) throw IllegalStateException("Activity unavailable")
            val intent = Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            activity.startActivity(intent)
        } catch (_: Exception) {
            mainHandler.removeCallbacks(timeout)
            pendingBackground = null
            result.error("BACKGROUND_FAILED", "Unable to move application to background", null)
        }
    }

    internal fun cancelPendingBackground(sessionGeneration: Int, activationGeneration: Int? = null) {
        val pending = pendingBackground ?: return
        if (pending.identity.session > sessionGeneration ||
            (activationGeneration != null && pending.identity.activation != activationGeneration)
        ) return
        pendingBackground = null
        mainHandler.removeCallbacks(pending.timeout)
        pending.result.error("BACKGROUND_CANCELLED", "Window activation was cancelled", null)
    }

    /** Dispatches one exact-connection click and retains its lock until its own reply. */
    internal fun notifyChannelLevel(
        snapshot: BackgroundControlSnapshot,
        productId: String,
        channelName: String,
        onFailure: () -> Unit,
        onComplete: () -> Unit,
    ) {
        val identity = BackgroundControlSession.Identity(
            snapshot.sessionGeneration,
            snapshot.activationGeneration,
        )
        val window = multiWindow ?: return
        val context = appContext ?: return
        if (window.identity != identity || !multiProductSession.isAttached(identity)) return
        if (!window.accepts(snapshot, productId, channelName)) return
        if (!isOverlayPermissionGranted(context) || !window.attached) {
            invalidateMultiProductWindow(window, if (!isOverlayPermissionGranted(context)) "permissionRevoked" else "windowDetached")
            return
        }
        val product = window.currentProduct(productId) ?: return
        val logical = product.logicalDeviceId ?: return
        val connection = product.connectionSessionId ?: return
        if (!product.canControl || product.connectionStatus != "connected") return
        val channel = product.channels.singleOrNull { it.channel == channelName } ?: return
        val nextIntensity = when (channel.level) {
            "off" -> 33
            "weak" -> 66
            "medium" -> 100
            "strong" -> 0
            else -> return
        }
        val key = BackgroundControlSession.ChannelKey(productId, logical, connection, channelName)
        val click = multiProductSession.beginClick(identity, key) ?: return
        fun fail() {
            if (!multiProductSession.failClick(click)) return
            ensureChannel()?.invokeMethod(
                "onFloatingWindowInvalidated",
                mapOf(
                    "sessionGeneration" to identity.session,
                    "activationGeneration" to identity.activation,
                    "reason" to "windowOperationFailed",
                ),
            )
            onFailure()
        }
        val timeout = Runnable {
            fail()
        }
        val target = ensureChannel()
        if (target == null) {
            fail()
            return
        }
        mainHandler.postDelayed(timeout, 5_000)
        target.invokeMethod(
            "onChannelLevelChanged",
            mapOf(
                "sessionGeneration" to identity.session,
                "activationGeneration" to identity.activation,
                "productId" to productId,
                "logicalDeviceId" to logical,
                "connectionSessionId" to connection,
                "channel" to channelName,
                "intensity" to nextIntensity,
            ),
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    mainHandler.removeCallbacks(timeout)
                    if (!multiProductSession.isClickPending(click)) return
                    if (result !is Boolean) {
                        fail()
                        return
                    }
                    if (multiProductSession.finishClick(click)) onComplete()
                }

                override fun error(code: String, message: String?, details: Any?) {
                    mainHandler.removeCallbacks(timeout)
                    fail()
                }

                override fun notImplemented() {
                    mainHandler.removeCallbacks(timeout)
                    fail()
                }
            },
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
