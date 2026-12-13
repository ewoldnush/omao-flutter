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
import java.security.MessageDigest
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
    private var unityResumed = false
    private var activityVisitToken: Long? = null
    private var hostStateRevision = 0L
    const val entryIntentKey = "omao.unity.entry"
    const val tokenIntentKey = "omao.unity.visit"
    private var lastFlutterMessageJson: String? = null
    private val visitRegistry = UnityVisitRegistry()
    private val availability = UnityAvailabilityState()
    private var availabilityToken: Long? = null
    private var availabilityAttempt: Long = 0
    private var activeUnityVisit: Long? = null
    private var lastUnityVisit: Long? = null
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
        entryOperationId: String?,
        visitToken: Long?,
    ) {
        visitRegistry.onUnityBound(visitToken)
        val active = visitRegistry.activeVisit()
        val legacy = active == null && entryOperationId == null && visitToken == null && activeUnityVisit != null
        if (!legacy && (active == null || active.entryOperationId != entryOperationId ||
            active.token != visitToken || activeUnityVisit != visitToken)) {
            Log.w(tag, "Rejecting stale Unity Activity binding")
            if (visitRegistry.returningVisit()?.token == visitToken) activity.returnToFlutter()
            return
        }
        val boundToken = if (legacy) activeUnityVisit else visitToken
        val sameRuntime = unityActivityRef?.get() === activity
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "bindUnityActivity activity=${activity.hashCode()} activeVisit=$activeUnityVisit",
        )
        unityActivityRef = WeakReference(activity)
        // A new Activity owns a new Unity runtime. Do not treat a ready signal
        // from a prior host as permission to send into this one.
        if (!sameRuntime) readyUnityActivityRef = null
        activityVisitToken = boundToken
        unityResumed = false
        unityInitialized = true
        flutterToUnityRelay = relay
        ensureFlutterChannelAttached()
        emitHostState()
    }

    fun onUnityActivityResumed(activity: UnityPlayerHostActivity) {
        val activeVisit = activeUnityVisit
        if (unityActivityRef?.get() !== activity || activeVisit == null ||
            activityVisitToken != activeVisit ||
            (visitRegistry.activeVisit()?.token != activeVisit && visitRegistry.activeVisit() != null)) return
        visitRegistry.onUnityResumed(activeVisit)
        val runtimeWasReady = readyUnityActivityRef?.get() === activity
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "onUnityActivityResumed activity=${activity.hashCode()} " +
                "activeVisit=$activeVisit runtimeWasReady=$runtimeWasReady",
        )
        unityInitialized = true
        unityVisible = true
        unityResumed = true
        availability.resumeIngress()
        ensureFlutterChannelAttached()
        if (runtimeWasReady) {
            readyUnityVisit = activeVisit
            flushPendingFlutterMessages()
        }
        emitHostState(lifecycle = "foreground")
        pumpAvailability()
    }

    fun onUnityActivityPaused(activity: UnityPlayerHostActivity) {
        val token = activity.intent.takeIf { it.hasExtra(tokenIntentKey) }
            ?.getLongExtra(tokenIntentKey, -1L)
        val returning = visitRegistry.returningVisit()
        visitRegistry.onUnityPaused(token)
        emitEndedIfReturned(returning)
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "onUnityActivityPaused activity=${activity.hashCode()} " +
                "activeVisit=$activeUnityVisit readyVisit=$readyUnityVisit",
        )
        val currentActivity = unityActivityRef?.get()
        if (currentActivity === activity && activityVisitToken == activeUnityVisit) {
            availability.suspendIngress()
            pendingFlutterMessages.removeAll { isStoryBootstrapMessage(it.json) }
            unityVisible = false
            unityResumed = false
            emitHostState(lifecycle = "suspended")
        }
    }

    fun onFlutterActivityResumed(resumed: Boolean) {
        val returning = visitRegistry.returningVisit()
        visitRegistry.onFlutterResumed(resumed)
        emitEndedIfReturned(returning)
    }

    private fun emitEndedIfReturned(previous: UnityVisitRegistry.Visit?) {
        if (previous == null || visitRegistry.returningVisit() != null ||
            visitRegistry.activeVisit() != null || visitRegistry.pendingVisit() != null ||
            visitRegistry.snapshot().status != "idle") return
        unityChannel?.invokeMethod("onUnityHostEvent", mapOf(
            "type" to "hostEnded", "entryOperationId" to previous.entryOperationId,
            "hostVisitToken" to previous.token, "nativeIncarnation" to visitRegistry.snapshot().incarnation))
    }

    fun onUnityActivityDestroyed(activity: UnityPlayerHostActivity) {
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "onUnityActivityDestroyed activity=${activity.hashCode()} " +
                "activeVisit=$activeUnityVisit",
        )
        val currentActivity = unityActivityRef?.get()
        if (currentActivity === activity) {
            emitRuntimeLost(activity)
            unityActivityRef = null
            unityResumed = false
            activityVisitToken = null
            readyUnityActivityRef = null
            flutterToUnityRelay = null
            unityVisible = false
            invalidateUnityVisit(reason = "activity-destroyed")
        }
    }

    fun onUnityRuntimeLost(activity: UnityPlayerHostActivity) {
        if (Looper.myLooper() == Looper.getMainLooper()) emitRuntimeLost(activity)
        else mainHandler.post { emitRuntimeLost(activity) }
    }

    private fun emitRuntimeLost(activity: UnityPlayerHostActivity) {
        val active = visitRegistry.activeVisit() ?: return
        if (unityActivityRef?.get() !== activity || activityVisitToken != active.token ||
            activeUnityVisit != active.token) return
        availability.closeIngress()
        unityChannel?.invokeMethod("onUnityHostEvent", mapOf(
            "type" to "runtimeLost", "entryOperationId" to active.entryOperationId,
            "hostVisitToken" to active.token, "nativeIncarnation" to visitRegistry.snapshot().incarnation))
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
            "queryUnityHostAdmission" -> mainHandler.post {
                val snapshot = visitRegistry.snapshot()
                result.success(mapOf("nativeIncarnation" to snapshot.incarnation,
                    "admissionRevision" to snapshot.revision, "status" to snapshot.status))
            }
            "advanceStorySceneGeneration" -> {
                val entry = call.argument<String>("entryOperationId")
                val incarnation = call.argument<String>("nativeIncarnation")
                val token = wireInteger(call.argument<Any>("hostVisitToken"))
                val generation = wireInteger(call.argument<Any>("sceneGeneration"))
                mainHandler.post {
                    if (entry.isNullOrBlank() || incarnation.isNullOrBlank() || token == null || generation == null) {
                        result.error("invalid_arguments", "Invalid Story scene identity", null)
                        return@post
                    }
                    val status = visitRegistry.advanceStoryScene(entry, token, incarnation, generation)
                    result.success(mapOf("entryOperationId" to entry, "nativeIncarnation" to incarnation,
                        "hostVisitToken" to token, "sceneGeneration" to generation,
                        "status" to status.name.lowercase()))
                }
            }
            "finishUnityVisit" -> {
                val entry = call.argument<String>("entryOperationId")
                val incarnation = call.argument<String>("nativeIncarnation")
                val token = wireInteger(call.argument<Any>("hostVisitToken"))
                val notify = call.argument<Boolean>("notifyUnity") == true
                val reason = (call.argument<String>("reason") ?: "unknown").take(64)
                mainHandler.post {
                    if (entry.isNullOrBlank() || incarnation != visitRegistry.snapshot().incarnation ||
                        (call.argument<Any>("hostVisitToken") != null && token == null)) {
                        result.error("stale_incarnation", "Invalid Unity terminal identity", null)
                        return@post
                    }
                    val existing = visitRegistry.terminal(entry)
                    val record = visitRegistry.startTerminal(entry, token, notify, reason)
                    if (record == null) {
                        if (token == null && visitRegistry.terminal(entry) == null) visitRegistry.cancel(entry)
                        result.success(mapOf("notification" to "stale", "hostState" to "unknown"))
                        return@post
                    }
                    if (existing != null && !record.complete) {
                        result.success(mapOf("notification" to "unknown", "hostState" to "unknown"))
                        return@post
                    }
                    if (existing == null) {
                        val active = visitRegistry.activeVisit()
                        record.notification = "skipped"
                        if (record.notificationRequested && active == record.visit && relayReadyFor(record.visit)) {
                            record.notification = try {
                                flutterToUnityRelay!!.invoke("{\"type\":\"exitScene\",\"data\":{}}")
                                "relayed"
                            } catch (error: Throwable) {
                                Log.e(tag, "Unity terminal relay failed", error)
                                "unknown"
                            }
                        }
                        when (visitRegistry.cancel(entry)) {
                            UnityVisitRegistry.Cancellation.ACTIVE -> {
                                emitHostState(forceUnavailable = true, visitOverride = active)
                                requestReturnToFlutter(record.visit.token)
                            }
                            UnityVisitRegistry.Cancellation.PENDING -> availability.end(record.visit.token)
                            UnityVisitRegistry.Cancellation.NONE -> Unit
                        }
                        record.hostState = when (visitRegistry.snapshot().status) {
                            "idle" -> "ended"
                            "returning" -> "returning"
                            else -> "unknown"
                        }
                        visitRegistry.completeTerminal(record)
                    }
                    result.success(mapOf("notification" to record.notification, "hostState" to record.hostState))
                }
            }
            "beginUnityVisit" -> {
                val entry = call.argument<String>("entryOperationId")
                val incarnation = call.argument<String>("nativeIncarnation")
                val revision = (call.argument<Number>("admissionRevision"))?.toLong()
                Log.i(tag, "UnityEntry beginUnityVisit entry=$entry")
                if (entry.isNullOrBlank() || incarnation.isNullOrBlank() || revision == null || revision < 0) {
                    result.error("invalid_arguments", "entry and admission evidence are required", null)
                } else {
                    mainHandler.post {
                        val visit = visitRegistry.begin(entry, incarnation, revision)
                        if (visit == null) {
                            Log.w(tag, "UnityEntry beginUnityVisit rejected entry=$entry")
                            result.error("host_admission_rejected", "Unity host admission changed or entry is stale", null)
                            return@post
                        }
                        if (availabilityToken != visit.token) {
                            availability.begin(visit.token)
                            availabilityToken = visit.token
                        }
                        Log.i(tag, "UnityEntry beginUnityVisit reserved entry=$entry visit=${visit.token}")
                        result.success(mapOf(
                            "entryOperationId" to entry,
                            "hostVisitToken" to visit.token,
                            "hostPresented" to presentedFor(visit),
                            "hostStateRevision" to hostStateRevision,
                            "canRelay" to relayReadyFor(visit),
                        ))
                    }
                }
            }
            "cancelUnityVisit" -> {
                handleNativeMethodCall(MethodCall("finishUnityVisit", mapOf(
                    "entryOperationId" to call.argument<String>("entryOperationId"),
                    "nativeIncarnation" to call.argument<String>("nativeIncarnation"),
                    "notifyUnity" to false,
                    "reason" to "cancel",
                )), object : MethodChannel.Result {
                    override fun success(value: Any?) = result.success(null)
                    override fun error(code: String, message: String?, details: Any?) = result.error(code, message, details)
                    override fun notImplemented() = result.notImplemented()
                })
            }
            "showUnityVisit" -> {
                val entry = call.argument<String>("entryOperationId")
                val incarnation = call.argument<String>("nativeIncarnation")
                Log.i(tag, "UnityEntry showUnityVisit entry=$entry")
                if (entry.isNullOrBlank()) {
                    result.error("invalid_arguments", "entryOperationId is required", null)
                } else {
                    launchUnity(result, entry, incarnation)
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
                if (visit != null && visitRegistry.requiresProtectedStoryData(visit) && isStoryBootstrapMessage(json)) {
                    result.success(null)
                    return
                }
                if (availability.isSuspended() && isStoryBootstrapMessage(json)) {
                    result.success(null)
                    return
                }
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
            "relayStorySceneMessage" -> {
                val entry = call.argument<String>("entryOperationId")
                val incarnation = call.argument<String>("nativeIncarnation")
                val token = wireInteger(call.argument<Any>("hostVisitToken"))
                val generation = wireInteger(call.argument<Any>("sceneGeneration"))
                val scope = call.argument<String>("scope") ?: "scene"
                val sequence = wireInteger(call.argument<Any>("dispatchSequence"))
                val operationId = call.argument<String>("dispatchOperationId")
                val json = call.argument<Any>("message").toJsonString()
                mainHandler.post {
                    if (entry.isNullOrBlank() || incarnation.isNullOrBlank() || token == null ||
                        generation == null || (scope != "scene" && scope != "catalog") ||
                        (scope == "scene" && generation <= 0) || (scope == "catalog" && generation != 0L) ||
                        sequence == null || sequence <= 0 ||
                        operationId != "$entry:$sequence" || json == null || messageType(json) !in
                        (if (scope == "catalog") setOf("userProgress", "restoreUnlockProgress")
                         else setOf("enterScene", "userProgress", "restoreUnlockProgress"))) {
                        result.error("invalid_arguments", "Invalid Story scene message", null)
                        return@post
                    }
                    fun reply(status: String) = result.success(mapOf(
                        "entryOperationId" to entry, "nativeIncarnation" to incarnation,
                        "hostVisitToken" to token, "sceneGeneration" to generation, "scope" to scope,
                        "dispatchSequence" to sequence, "dispatchOperationId" to operationId,
                        "status" to status))
                    val gate = if (scope == "catalog") visitRegistry.storyCatalogGate(entry, token, incarnation)
                        else visitRegistry.storySceneGate(entry, token, incarnation, generation)
                    if (gate != UnityVisitRegistry.SceneGate.REGISTERED) {
                        reply(gate.name.lowercase())
                        return@post
                    }
                    val digest = MessageDigest.getInstance("SHA-256").digest(json.toByteArray(Charsets.UTF_8))
                        .joinToString("") { "%02x".format(it.toInt() and 0xff) }
                    val decision = visitRegistry.startStoryDispatch(entry, token, generation, sequence, digest)
                    if (decision != "started") {
                        reply(decision)
                        return@post
                    }
                    val visit = visitRegistry.activeVisit()
                    val relay = flutterToUnityRelay
                    if (visit == null || !relayReadyFor(visit) || relay == null) {
                        visitRegistry.finishStoryDispatch("not_ready")
                        reply("not_ready")
                        return@post
                    }
                    // The gate and host are checked on this same main-thread
                    // turn immediately before the actual relay call.
                    try {
                        relay(json)
                        visitRegistry.finishStoryDispatch("relayed")
                        reply("relayed")
                    } catch (_: Throwable) {
                        visitRegistry.finishStoryDispatch("unknown")
                        reply("unknown")
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun launchUnity(result: MethodChannel.Result, entryOperationId: String? = null, incarnation: String? = null) {
        val hostActivity = hostActivityRef?.get()
        if (hostActivity == null) {
            Log.w(tag, "UnityEntry launch failed missing host activity entry=$entryOperationId")
            result.error(
                "missing_host_activity",
                "Unity host activity is unavailable.",
                null,
            )
            return
        }

        mainHandler.post {
            try {
                if (entryOperationId != null && incarnation != visitRegistry.snapshot().incarnation) {
                    result.error("stale_incarnation", "Unity registry has changed", null)
                    return@post
                }
                ensureFlutterChannelAttached()
                val visit = if (entryOperationId == null) {
                    visitRegistry.nextLegacyToken() ?: run {
                        result.error("host_admission_rejected", "Unity host is not idle", null)
                        return@post
                    }
                } else {
                    val reserved = visitRegistry.activate(entryOperationId)
                    if (reserved == null) {
                        Log.w(tag, "UnityEntry launch rejected stale entry=$entryOperationId")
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
                lastUnityVisit = visit
                unityResumed = false
                if (entryOperationId == null) availability.activateLegacyIngress()
                else availability.activateIngress(visit)
                readyUnityVisit = null
                pendingFlutterMessages.clear()
                if (BuildConfig.DEBUG) Log.d(tag, "launchUnity visit=$visit")
                val intent = Intent(hostActivity, UnityPlayerHostActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    if (entryOperationId != null) {
                        putExtra(entryIntentKey, entryOperationId)
                        putExtra(tokenIntentKey, visit)
                    }
                }
                Log.i(tag, "UnityEntry startActivity entry=$entryOperationId visit=$visit")
                hostActivity.startActivity(intent)
                Log.i(tag, "UnityEntry startActivity returned entry=$entryOperationId visit=$visit")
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
        Log.i(tag, "UnityEntry initUnityEngine acknowledged; UnityPlayer starts in Activity")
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
        if (!unityVisible || !unityResumed || activityVisitToken != visit) {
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
            if (visitRegistry.requiresProtectedStoryData(visit) && isStoryBootstrapMessage(nextMessage.json)) {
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

    private fun presentedFor(visit: UnityVisitRegistry.Visit): Boolean =
        UnityHostEvidence.presented(visit.token, activeUnityVisit, activityVisitToken,
            unityResumed, unityActivityRef?.get()?.let { !it.isFinishing && !it.isDestroyed } == true)

    private fun relayReadyFor(visit: UnityVisitRegistry.Visit): Boolean =
        UnityHostEvidence.canRelay(presentedFor(visit), visit.token, readyUnityVisit,
            flutterToUnityRelay != null)

    private fun emitHostState(
        forceUnavailable: Boolean = false,
        visitOverride: UnityVisitRegistry.Visit? = null,
        lifecycle: String? = null,
    ) {
        val visit = visitOverride ?: visitRegistry.activeVisit() ?: return
        val presented = !forceUnavailable && presentedFor(visit)
        val canRelay = presented && relayReadyFor(visit)
        hostStateRevision++
        val event = UnityHostEventFactory.hostState(visit, presented, canRelay, hostStateRevision).toMutableMap()
        if (lifecycle != null) event["lifecycle"] = lifecycle
        unityChannel?.invokeMethod("onUnityHostEvent", event)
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
            !unityResumed || activityVisitToken != visit.token || readyUnityVisit != visit.token) return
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
        val returningToken = activeUnityVisit
        val returningActivity = unityActivityRef?.get()
        invalidateUnityVisit(reason = "return-to-flutter")
        mainHandler.post {
            if (activeUnityVisit != null || lastUnityVisit != returningToken ||
                unityActivityRef?.get() !== returningActivity) return@post
            val activity = returningActivity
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
                Log.i(tag, "UnityEntry unityReady received activeVisit=$activeUnityVisit ingressVisit=${ingress.token}")
                val activity = unityActivityRef?.get()
                if (activity != null && activeUnityVisit != null &&
                    activityVisitToken == activeUnityVisit &&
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
        activityVisitToken = null
        unityResumed = false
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

    private fun isStoryBootstrapMessage(json: String): Boolean =
        messageType(json) in setOf("enterScene", "userProgress", "restoreUnlockProgress")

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
