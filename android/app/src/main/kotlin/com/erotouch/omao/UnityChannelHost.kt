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
    private val visitRegistry = UnityVisitRegistry()
    private val availability = UnityAvailabilityState()
    private var availabilityToken: Long? = null
    private var availabilityAttempt: Long = 0
    private var activeUnityVisit: Long? = null
    private var readyUnityVisit: Long? = null
    private var readyUnityActivityRef: WeakReference<UnityPlayerHostActivity>? = null

    private data class PendingFlutterMessage(
        val visit: Long,
        val json: String,
    )

    private val pendingFlutterMessages = ArrayDeque<PendingFlutterMessage>()
    private var flutterToUnityRelay: ((String) -> Unit)? = null

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        hostActivityRef = WeakReference(activity)
        attachChannels(messenger)
        emitHostState()
        pumpAvailability()
        if (BuildConfig.DEBUG) Log.d(tag, "attach hostActivity=${activity.hashCode()}")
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
            if (BuildConfig.DEBUG) Log.d(tag, "ensureFlutterChannelAttached: re-attaching without host activity ref")
            attachChannels(engine.dartExecutor.binaryMessenger)
            emitHostState()
            pumpAvailability()
        }

        val attached = unityChannel != null
        if (BuildConfig.DEBUG) Log.d(tag, "ensureFlutterChannelAttached: attached=$attached")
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
        emitHostState(forceUnavailable = true)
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
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "bindUnityActivity activity=${activity.hashCode()} activeVisit=$activeUnityVisit",
        )
        unityActivityRef = WeakReference(activity)
        // A new Activity owns a new Unity runtime. Do not treat a ready signal
        // from a prior host as permission to send into this one.
        readyUnityActivityRef = null
        unityInitialized = true
        unityVisible = true
        flutterToUnityRelay = relay
        ensureFlutterChannelAttached()
        emitHostState()
    }

    fun onUnityActivityResumed(activity: UnityPlayerHostActivity) {
        val activeVisit = activeUnityVisit
        val runtimeWasReady = readyUnityActivityRef?.get() === activity
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "onUnityActivityResumed activity=${activity.hashCode()} " +
                "activeVisit=$activeVisit runtimeWasReady=$runtimeWasReady",
        )
        unityActivityRef = WeakReference(activity)
        unityInitialized = true
        unityVisible = true
        ensureFlutterChannelAttached()
        if (activeVisit != null && runtimeWasReady) {
            readyUnityVisit = activeVisit
            flushPendingFlutterMessages()
        }
        emitHostState()
        pumpAvailability()
    }

    fun onUnityActivityPaused(activity: UnityPlayerHostActivity) {
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "onUnityActivityPaused activity=${activity.hashCode()} " +
                "activeVisit=$activeUnityVisit readyVisit=$readyUnityVisit",
        )
        val currentActivity = unityActivityRef?.get()
        if (currentActivity === activity) {
            unityVisible = false
            emitHostState()
        }
    }

    fun onUnityActivityDestroyed(activity: UnityPlayerHostActivity) {
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "onUnityActivityDestroyed activity=${activity.hashCode()} " +
                "activeVisit=$activeUnityVisit",
        )
        val currentActivity = unityActivityRef?.get()
        if (currentActivity === activity) {
            unityActivityRef = null
            readyUnityActivityRef = null
            flutterToUnityRelay = null
            unityVisible = false
            invalidateUnityVisit(reason = "activity-destroyed")
        }
    }

    fun notifyUnityExitRequested() {
        if (BuildConfig.DEBUG) Log.d(tag, "notifyUnityExitRequested")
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
        if (BuildConfig.DEBUG) Log.d(tag, "onUnityMessage type=${messageType(json)} length=${json.length}")
        availability.captureAndEnqueue { ingress ->
            if (isRequestExitMessage(json) && (ingress.token != null || ingress.legacy)) {
                requestReturnToFlutter(ingress.token)
            }
            forwardUnityMessage(json, ingress)
        }
    }

    fun getLastFlutterMessageJson(): String? = lastFlutterMessageJson

    internal fun handleNativeMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "beginUnityVisit" -> {
                val entry = call.argument<String>("entryOperationId")
                if (entry.isNullOrBlank()) {
                    result.error("invalid_arguments", "entryOperationId is required", null)
                } else {
                    mainHandler.post {
                        val visit = visitRegistry.begin(entry)
                        if (visit == null) {
                            result.error("stale_entry", "Invalid or retired Unity entry", null)
                            return@post
                        }
                        if (availabilityToken != visit.token) {
                            availability.begin(visit.token)
                            availabilityToken = visit.token
                        }
                        result.success(mapOf(
                            "entryOperationId" to entry,
                            "hostVisitToken" to visit.token,
                            "canRelay" to (activeUnityVisit == visit.token &&
                                unityVisible && readyUnityVisit == visit.token &&
                                flutterToUnityRelay != null),
                        ))
                    }
                }
            }
            "cancelUnityVisit" -> {
                val entry = call.argument<String>("entryOperationId")
                mainHandler.post {
                    if (entry != null) {
                        val pending = visitRegistry.pendingVisit()
                        val active = visitRegistry.activeVisit()
                        when (visitRegistry.cancel(entry)) {
                            UnityVisitRegistry.Cancellation.ACTIVE -> {
                                emitHostState(forceUnavailable = true, visitOverride = active)
                                requestReturnToFlutter()
                            }
                            UnityVisitRegistry.Cancellation.PENDING -> {
                                if (pending != null) availability.end(pending.token)
                            }
                            UnityVisitRegistry.Cancellation.NONE -> Unit
                        }
                    }
                    result.success(null)
                }
            }
            "showUnityVisit" -> {
                val entry = call.argument<String>("entryOperationId")
                if (entry.isNullOrBlank()) {
                    result.error("invalid_arguments", "entryOperationId is required", null)
                } else {
                    launchUnity(result, entry)
                }
            }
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

                val visit = activeUnityVisit
                if (visit == null) {
                    Log.w(
                        tag,
                        "dropFlutterMessage type=${messageType(json)} reason=no-active-visit",
                    )
                    result.success(null)
                    return
                }

                lastFlutterMessageJson = json
                pendingFlutterMessages.addLast(
                    PendingFlutterMessage(visit = visit, json = json),
                )
                if (BuildConfig.DEBUG) Log.d(
                    tag,
                    "queueFlutterMessage type=${messageType(json)} visit=$visit " +
                        "readyVisit=$readyUnityVisit pending=${pendingFlutterMessages.size}",
                )
                flushPendingFlutterMessages()
                result.success(null)
            }
            "submitUnityState" -> submitUnityState(call, result)
            else -> result.notImplemented()
        }
    }

    private fun launchUnity(result: MethodChannel.Result, entryOperationId: String? = null) {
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
                val visit = if (entryOperationId == null) {
                    visitRegistry.nextLegacyToken()
                } else {
                    val reserved = visitRegistry.activate(entryOperationId)
                    if (reserved == null) {
                        result.error("stale_entry", "Unity entry is no longer pending", null)
                        return@post
                    }
                    reserved.token
                }
                if (activeUnityVisit == visit) {
                    result.success(null)
                    return@post
                }
                activeUnityVisit = visit
                if (entryOperationId == null) availability.activateLegacyIngress()
                else availability.activateIngress(visit)
                readyUnityVisit = null
                pendingFlutterMessages.clear()
                if (BuildConfig.DEBUG) Log.d(tag, "launchUnity visit=$visit")
                val intent = Intent(hostActivity, UnityPlayerHostActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
                hostActivity.startActivity(intent)
                unityVisible = true
                emitHostState()
                pumpAvailability()
                result.success(null)
            } catch (error: Throwable) {
                if (entryOperationId == null) availability.closeIngress()
                if (entryOperationId != null) {
                    val cancellation = visitRegistry.cancel(entryOperationId)
                    if (cancellation == UnityVisitRegistry.Cancellation.ACTIVE) {
                        invalidateUnityVisit(reason = "launch-failed")
                    }
                }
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
            if (BuildConfig.DEBUG) Log.d(tag, "dismissUnity")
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
            availability.closeIngress()
            if (BuildConfig.DEBUG) Log.d(tag, "destroyUnity")
            emitHostState(forceUnavailable = true)
            availabilityToken?.let { availability.end(it) }
            unityInitialized = false
            unityVisible = false
            flutterToUnityRelay = null
            unityActivityRef?.get()?.destroyUnityAndFinish()
            unityActivityRef = null
            readyUnityActivityRef = null
            visitRegistry.clear()
            activeUnityVisit = null
            readyUnityVisit = null
            pendingFlutterMessages.clear()
            result.success(null)
        }
    }

    private fun setFlutterToUnityRelay(relay: ((String) -> Unit)?) {
        flutterToUnityRelay = relay
        flushPendingFlutterMessages()
    }

    private fun flushPendingFlutterMessages() {
        val visit = activeUnityVisit
        if (visit == null || readyUnityVisit != visit) {
            if (BuildConfig.DEBUG) Log.d(
                tag,
                "flushPendingFlutterMessages deferred activeVisit=$visit " +
                    "readyVisit=$readyUnityVisit pending=${pendingFlutterMessages.size}",
            )
            return
        }
        if (!unityVisible) {
            if (BuildConfig.DEBUG) Log.d(
                tag,
                "flushPendingFlutterMessages deferred visible=false pending=${pendingFlutterMessages.size}",
            )
            return
        }
        val relay = flutterToUnityRelay ?: return
        while (pendingFlutterMessages.isNotEmpty()) {
            val nextMessage = pendingFlutterMessages.first()
            if (nextMessage.visit != visit) {
                if (BuildConfig.DEBUG) Log.d(
                    tag,
                    "dropFlutterMessage type=${messageType(nextMessage.json)} " +
                        "messageVisit=${nextMessage.visit} activeVisit=$visit",
                )
                pendingFlutterMessages.removeFirst()
                continue
            }
            try {
                if (BuildConfig.DEBUG) Log.d(
                    tag,
                    "relayFlutterMessage type=${messageType(nextMessage.json)} visit=$visit",
                )
                relay(nextMessage.json)
                pendingFlutterMessages.removeFirst()
            } catch (error: Throwable) {
                Log.e(tag, "Failed to relay Flutter message into Unity", error)
                return
            }
        }
    }

    private fun emitHostState(
        forceUnavailable: Boolean = false,
        visitOverride: UnityVisitRegistry.Visit? = null,
    ) {
        val visit = visitOverride ?: visitRegistry.activeVisit() ?: return
        unityChannel?.invokeMethod("onUnityHostEvent", UnityHostEventFactory.hostState(
            visit, !forceUnavailable && activeUnityVisit == visit.token && unityVisible &&
                readyUnityVisit == visit.token && flutterToUnityRelay != null,
        ))
    }

    private fun submitUnityState(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val token = wireInteger(args?.get("hostVisitToken"))
        val revision = wireInteger(args?.get("availabilityRevision"))
        val attempt = wireInteger(args?.get("attemptId"))
        val closed = wireInteger(args?.get("closedSyncGeneration"))
        val gate = wireInteger(args?.get("gateGeneration"))
        val canStart = args?.get("canAcceptStart") as? Boolean
        val resync = args?.get("resync") as? Boolean ?: false
        val stateJson = args?.get("bluetoothState").toJsonString()
        val toggleJson = args?.get("bluetoothToggle").toJsonString()
        val statePayload = (args?.get("bluetoothState") as? Map<*, *>)?.get("data") as? Map<*, *>
        val togglePayload = (args?.get("bluetoothToggle") as? Map<*, *>)?.get("data") as? Map<*, *>
        val enabled = togglePayload?.get("enabled") as? Boolean
        if (token == null || token < 0 || revision == null || revision < 0 ||
            attempt == null || attempt < 0 || closed == null || closed < 0 ||
            gate == null || gate < 0 || canStart == null ||
            (args?.containsKey("resync") == true && args?.get("resync") !is Boolean) ||
            stateJson == null || toggleJson == null ||
            statePayload?.get("connected") !is Boolean || enabled == null ||
            messageType(stateJson) != "bluetoothState" || messageType(toggleJson) != "bluetoothToggle") {
            result.error("invalid_arguments", "Invalid Unity state envelope", null)
            return
        }
        mainHandler.post {
            val snapshot = UnityAvailabilityState.Snapshot(
                token, revision, closed, gate, canStart, enabled, stateJson, toggleJson,
            )
            val status = availability.register(snapshot, resync)
            if (status == UnityAvailabilityState.Registration.QUEUED) availabilityAttempt = attempt
            val wireStatus = when (status) {
                UnityAvailabilityState.Registration.QUEUED -> "queued"
                UnityAvailabilityState.Registration.STALE -> "stale"
                UnityAvailabilityState.Registration.DROPPED -> "dropped"
                UnityAvailabilityState.Registration.CONFLICT -> "failed"
            }
            result.success(mapOf("hostVisitToken" to token, "availabilityRevision" to revision,
                "attemptId" to attempt, "status" to wireStatus))
            if (status == UnityAvailabilityState.Registration.QUEUED) {
                val visit = visitRegistry.activeVisit()
                if (!resync && visit != null && visit.token == token && availability.wasRelayed(snapshot)) {
                    emitRelayResult(visit, snapshot, attempt, true)
                } else {
                    pumpAvailability()
                }
            }
        }
    }

    private fun wireInteger(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    private fun pumpAvailability() {
        val visit = visitRegistry.activeVisit() ?: return
        if (visit.token != activeUnityVisit || !availability.ownsHost(visit.token) ||
            !unityVisible || readyUnityVisit != visit.token) return
        val relay = flutterToUnityRelay ?: return
        val attempt = availabilityAttempt
        val outcome = UnityAvailabilityPump.run(availability, true, relay) ?: return
        val snapshot = outcome.snapshot
        emitRelayResult(visit, snapshot, attempt, outcome.success)
        if (outcome.success) mainHandler.post { pumpAvailability() }
    }

    private fun emitRelayResult(
        visit: UnityVisitRegistry.Visit,
        snapshot: UnityAvailabilityState.Snapshot,
        attempt: Long,
        success: Boolean,
    ) {
        unityChannel?.invokeMethod("onUnityHostEvent", UnityHostEventFactory.relayResult(
            visit, snapshot, attempt, success,
        ))
    }

    private fun requestReturnToFlutter(expectedToken: Long? = null) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            mainHandler.post { requestReturnToFlutter(expectedToken) }
            return
        }
        if (expectedToken != null && activeUnityVisit != expectedToken) return
        invalidateUnityVisit(reason = "return-to-flutter")
        mainHandler.post {
            if (activeUnityVisit != null) return@post
            val activity = unityActivityRef?.get()
            if (BuildConfig.DEBUG) Log.d(
                tag,
                "requestReturnToFlutter activity=${activity?.hashCode()} visible=$unityVisible",
            )
            unityVisible = false
            activity?.returnToFlutter()
        }
    }

    private fun forwardUnityMessage(json: String) {
        availability.captureAndEnqueue { forwardUnityMessage(json, it) }
    }

    private fun forwardUnityMessage(json: String, ingress: UnityAvailabilityState.Ingress) {
        mainHandler.post {
            if (!ensureFlutterChannelAttached()) {
                Log.w(tag, "Dropped Unity message because Flutter channel is not attached")
                return@post
            }
            val channel = unityChannel ?: return@post
            val type = messageType(json)
            val deviceMessage = type == "bluetoothToggle" || type == "bluetoothSignal" || type == "bluetoothSignalEnded"
            if (deviceMessage && ingress.token == null && !ingress.legacy) return@post
            if (type == "unityReady") {
                val activity = unityActivityRef?.get()
                if (activity != null && activeUnityVisit != null &&
                    (ingress.legacy || ingress.token == activeUnityVisit)) {
                    readyUnityActivityRef = WeakReference(activity)
                    readyUnityVisit = activeUnityVisit
                    if (BuildConfig.DEBUG) Log.d(
                        tag,
                        "unityReady activity=${activity.hashCode()} visit=$activeUnityVisit " +
                            "pending=${pendingFlutterMessages.size}",
                    )
                    flushPendingFlutterMessages()
                    emitHostState()
                    pumpAvailability()
                } else {
                    Log.w(
                        tag,
                        "ignoreUnityReady activity=$activity activeVisit=$activeUnityVisit",
                    )
                }
            }
            if (BuildConfig.DEBUG) Log.d(
                tag,
                "forwardUnityMessage type=$type visit=$activeUnityVisit readyVisit=$readyUnityVisit",
            )
            val evidence = ingress.evidence()
            if (evidence != null) channel.invokeMethod("onUnityIngress", mapOf("json" to json, "evidence" to evidence))
            else channel.invokeMethod("onUnityMessage", json)
        }
    }

    private fun invalidateUnityVisit(reason: String) {
        val visit = activeUnityVisit
        availability.closeIngress()
        emitHostState(forceUnavailable = true)
        if (visit != null) availability.end(visit)
        visitRegistry.endActive(visit)
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "invalidateUnityVisit reason=$reason visit=$visit " +
                "readyVisit=$readyUnityVisit pending=${pendingFlutterMessages.size}",
        )
        activeUnityVisit = null
        readyUnityVisit = null
        pendingFlutterMessages.clear()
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
        for ((key, value) in map.entries.sortedBy { it.key?.toString() ?: "" }) {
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
