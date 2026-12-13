package com.erotouch.omao

import java.util.UUID
import java.util.ArrayDeque

/** All mutations and admission checks run on the Android main thread. */
internal class UnityVisitRegistry {
    internal data class Visit(val entryOperationId: String, val token: Long)
    internal enum class Cancellation { NONE, PENDING, ACTIVE }
    internal enum class SceneGate { REGISTERED, STALE, NOT_REGISTERED, INVALID_HOST, INVALID_GENERATION }
    internal enum class Ownership { UNKNOWN, FLUTTER, LAUNCHING, UNITY, RETURNING }
    internal data class Snapshot(val incarnation: String, val revision: Long, val status: String)
    internal data class TerminalRecord(val visit: Visit, val notificationRequested: Boolean, val reason: String,
        var notification: String = "unknown", var hostState: String = "unknown", var complete: Boolean = false)
    internal data class DispatchRecord(val visit: Visit, val generation: Long, val sequence: Long,
        val digest: String, var status: String = "in_progress")

    private val incarnation = UUID.randomUUID().toString()
    private var revision = 0L
    private var nextToken = 0L
    private var pending: Visit? = null
    private var active: Visit? = null
    private var returning: Visit? = null
    private var legacyToken: Long? = null
    private var legacyReturning = false
    private var ownership = Ownership.UNKNOWN
    private var latestEntryGeneration = 0L
    private var sceneVisit: Visit? = null
    private var latestSceneGeneration = 0L
    private var protectedStoryVisit: Visit? = null
    private var dispatchVisit: Visit? = null
    private var dispatchHighWatermark = 0L
    private val terminals = LinkedHashMap<String, TerminalRecord>()
    private val dispatches = HashMap<String, DispatchRecord>()
    private val resultOrder = ArrayDeque<String>()
    private var dispatchInFlight: DispatchRecord? = null
    private var flutterResumed = false
    private var unityPaused = true
    private var launchSettled = true

    fun activeVisit(): Visit? = active
    fun pendingVisit(): Visit? = pending
    fun returningVisit(): Visit? = returning
    fun terminal(entry: String): TerminalRecord? = terminals[entry]
    val completedResultCount: Int get() = resultOrder.size

    private fun retainResult(key: String) {
        resultOrder.addLast(key)
        while (resultOrder.size > 32) {
            val evicted = resultOrder.removeFirst()
            if (evicted.startsWith("t:")) terminals.remove(evicted.substring(2))
            else dispatches.remove(evicted.substring(2))
        }
    }

    /** Main-thread-only gate. Registration is permitted before activation. */
    fun advanceStoryScene(entry: String, token: Long, expectedIncarnation: String, generation: Long): SceneGate {
        if (generation <= 0) return SceneGate.INVALID_GENERATION
        val visit = listOfNotNull(active, pending).firstOrNull {
            it.entryOperationId == entry && it.token == token
        } ?: return SceneGate.INVALID_HOST
        if (expectedIncarnation != incarnation) return SceneGate.INVALID_HOST
        if (sceneVisit != visit) {
            sceneVisit = visit
            latestSceneGeneration = 0
        }
        if (generation < latestSceneGeneration) return SceneGate.STALE
        latestSceneGeneration = generation
        protectedStoryVisit = visit
        return SceneGate.REGISTERED
    }

    fun storyCatalogGate(entry: String, token: Long, expectedIncarnation: String): SceneGate {
        val visit = active ?: return SceneGate.INVALID_HOST
        if (expectedIncarnation != incarnation || visit.entryOperationId != entry || visit.token != token ||
            terminals[entry] != null) return SceneGate.INVALID_HOST
        protectedStoryVisit = visit
        return SceneGate.REGISTERED
    }

    fun requiresProtectedStoryData(token: Long): Boolean =
        active?.let { it.token == token && protectedStoryVisit == it } == true

    /** Must be called again immediately before each native relay invocation. */
    fun storySceneGate(entry: String, token: Long, expectedIncarnation: String, generation: Long): SceneGate {
        if (generation <= 0) return SceneGate.INVALID_GENERATION
        val visit = active ?: return SceneGate.INVALID_HOST
        if (expectedIncarnation != incarnation || visit.entryOperationId != entry || visit.token != token) {
            return SceneGate.INVALID_HOST
        }
        if (terminals[entry] != null) return SceneGate.INVALID_HOST
        if (sceneVisit != visit || generation > latestSceneGeneration) return SceneGate.NOT_REGISTERED
        return if (generation < latestSceneGeneration) SceneGate.STALE else SceneGate.REGISTERED
    }
    /** Retired sequences never obtain another opportunity to invoke Unity. */
    fun claimStoryDispatch(entry: String, token: Long, sequence: Long): Boolean {
        val visit = active ?: return false
        if (visit.entryOperationId != entry || visit.token != token || sequence <= 0) return false
        if (dispatchVisit != visit) { dispatchVisit = visit; dispatchHighWatermark = 0 }
        if (sequence <= dispatchHighWatermark) return false
        dispatchHighWatermark = sequence
        return true
    }

    /** Called only after host/incarnation/generation validation on the main thread. */
    fun startStoryDispatch(entry: String, token: Long, generation: Long, sequence: Long, digest: String): String {
        val visit = active ?: return "invalid_host"
        if (visit.entryOperationId != entry || visit.token != token || sequence <= 0) return "invalid_host"
        if (terminals[entry] != null) return "invalid_host"
        val key = "$entry:$sequence"
        val known = dispatchInFlight?.takeIf { it.visit == visit && it.sequence == sequence } ?: dispatches[key]
        if (known != null) {
            if (known.visit != visit || known.generation != generation || known.digest != digest) return "identity_conflict"
            return known.status
        }
        if (dispatchVisit == visit && sequence <= dispatchHighWatermark) return "retired_unknown"
        if (dispatchInFlight != null) return "busy"
        if (!claimStoryDispatch(entry, token, sequence)) return "retired_unknown"
        dispatchInFlight = DispatchRecord(visit, generation, sequence, digest)
        return "started"
    }

    fun finishStoryDispatch(status: String) {
        val record = dispatchInFlight ?: return
        dispatchInFlight = null
        record.status = status
        val key = "${record.visit.entryOperationId}:${record.sequence}"
        dispatches[key] = record
        retainResult("d:$key")
    }
    fun startTerminal(entry: String, token: Long?, notify: Boolean, reason: String = "unknown"): TerminalRecord? {
        val existing = terminals[entry]
        if (existing != null) return if (token == null || token == existing.visit.token) existing else null
        val visit = listOfNotNull(active, pending, returning).firstOrNull { it.entryOperationId == entry }
            ?: return null
        if (token != null && token != visit.token) return null
        val record = TerminalRecord(visit, notify, reason)
        terminals[entry] = record
        return record
    }
    fun completeTerminal(record: TerminalRecord) {
        if (record.complete) return
        record.complete = true
        retainResult("t:${record.visit.entryOperationId}")
    }
    private fun changed() { check(revision < Long.MAX_VALUE); revision++ }
    fun snapshot(): Snapshot = Snapshot(incarnation, revision, when {
        returning != null || legacyReturning || ownership == Ownership.RETURNING -> "returning"
        active != null || pending != null || ownership == Ownership.UNITY || ownership == Ownership.LAUNCHING -> "occupied"
        ownership == Ownership.FLUTTER && flutterResumed -> "idle"
        else -> "unknown"
    })

    private fun entryGeneration(entry: String): Long? {
        val parts = entry.split(':')
        if (parts.size != 3) return null
        val session = parts[0].toLongOrNull() ?: return null
        val visit = parts[1].toLongOrNull() ?: return null
        val generation = parts[2].toLongOrNull() ?: return null
        if (session <= 0 || visit <= 0 || generation <= 0) return null
        return generation
    }

    fun begin(entry: String, expectedIncarnation: String, expectedRevision: Long): Visit? {
        val generation = entryGeneration(entry) ?: return null
        if (expectedIncarnation != incarnation) return null
        pending?.takeIf { it.entryOperationId == entry }?.let { return it }
        active?.takeIf { it.entryOperationId == entry }?.let { return it }
        if (expectedRevision != revision || snapshot().status != "idle" ||
            generation <= latestEntryGeneration || nextToken == Long.MAX_VALUE) return null
        latestEntryGeneration = generation
        return Visit(entry, ++nextToken).also { pending = it; changed() }
    }

    fun activate(entry: String): Visit? {
        active?.takeIf { it.entryOperationId == entry }?.let { return it }
        if (active != null || returning != null) return null
        val next = pending?.takeIf { it.entryOperationId == entry } ?: return null
        pending = null
        active = next
        ownership = Ownership.LAUNCHING
        launchSettled = false
        unityPaused = false
        changed()
        return next
    }

    fun cancel(entry: String): Cancellation {
        val generation = entryGeneration(entry) ?: return Cancellation.NONE
        if (generation > latestEntryGeneration) { latestEntryGeneration = generation; changed() }
        if (pending?.entryOperationId == entry) {
            pending = null
            changed()
            return Cancellation.PENDING
        }
        if (active?.entryOperationId == entry) {
            returning = active
            active = null
            ownership = Ownership.RETURNING
            changed()
            settleReturn()
            return Cancellation.ACTIVE
        }
        return Cancellation.NONE
    }

    fun endActive(token: Long?) {
        active?.takeIf { it.token == token }?.let { cancel(it.entryOperationId) }
        if (token != null && token == legacyToken && !legacyReturning) {
            legacyReturning = true
            ownership = Ownership.RETURNING
            changed()
            settleReturn()
        }
    }

    fun onFlutterResumed(resumed: Boolean) {
        if (flutterResumed != resumed) { flutterResumed = resumed; changed() }
        if (resumed && active == null && returning == null && !legacyReturning && ownership == Ownership.UNKNOWN && unityPaused) {
            ownership = Ownership.FLUTTER
            changed()
        }
        settleReturn()
    }

    fun onUnityBound(token: Long?) {
        if ((token != null && (token == active?.token || token == returning?.token)) ||
            (token == null && legacyToken != null)) {
            launchSettled = true
            changed()
        }
    }

    fun onUnityResumed(token: Long?) {
        if (token != active?.token || token == null) return
        launchSettled = true
        unityPaused = false
        if (ownership != Ownership.UNITY) { ownership = Ownership.UNITY; changed() }
    }

    fun onUnityPaused(token: Long?) {
        if (token == null && legacyToken == null) return
        if (token != null && token != active?.token && token != returning?.token) return
        if (!unityPaused) { unityPaused = true; changed() }
        settleReturn()
    }

    private fun settleReturn() {
        if ((returning != null || legacyReturning) && flutterResumed && unityPaused && launchSettled) {
            returning = null
            legacyReturning = false
            legacyToken = null
            ownership = Ownership.FLUTTER
            changed()
        }
    }

    fun nextLegacyToken(): Long? {
        if (snapshot().status != "idle" || nextToken == Long.MAX_VALUE) return null
        ownership = Ownership.LAUNCHING
        unityPaused = false
        launchSettled = false
        changed()
        return (++nextToken).also { legacyToken = it }
    }

    fun clear() {
        pending = null
        active?.let { returning = it }
        active = null
        ownership = if (returning != null) Ownership.RETURNING else Ownership.UNKNOWN
        changed()
    }
}
