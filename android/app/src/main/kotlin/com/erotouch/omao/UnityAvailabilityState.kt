package com.erotouch.omao

/** Main-thread-owned version gate and bounded pending / in-flight state. */
internal class UnityAvailabilityState {
    data class Snapshot(
        val hostVisitToken: Long,
        val revision: Long,
        val closedSyncGeneration: Long,
        val gateGeneration: Long,
        val canAcceptStart: Boolean,
        val enabled: Boolean,
        val bluetoothState: String,
        val bluetoothToggle: String,
    )

    enum class Registration { QUEUED, STALE, DROPPED, CONFLICT }

    private var hostToken: Long? = null
    private var latest: Snapshot? = null
    private var pending: Snapshot? = null
    private var inFlight: Snapshot? = null
    private var relayedRevision: Long? = null
    private var closedRelayGeneration: Long? = null
    private var closedRelayRevision: Long? = null
    private var activeIngressToken: Long? = null
    private var legacyIngress = false
    private var ingressSequence: Long = 0

    @Synchronized
    fun ownsHost(token: Long): Boolean = hostToken == token

    data class Ingress(val sequence: Long, val token: Long?, val gate: GateSnapshot?, val legacy: Boolean) {
        fun evidence(): Map<String, Any?>? = token?.let {
            mapOf("ingressSequence" to sequence, "hostVisitToken" to it,
                "gateGeneration" to gate?.gateGeneration,
                "allowedAtIngress" to (gate?.allowed ?: false),
                "closedSyncGeneration" to gate?.closedSyncGeneration,
                "relayedRevision" to gate?.relayedRevision)
        }
    }

    @Synchronized fun activateIngress(token: Long) {
        activeIngressToken = token.takeIf { hostToken == it }
        legacyIngress = false
    }
    @Synchronized fun activateLegacyIngress() { activeIngressToken = null; legacyIngress = true }
    @Synchronized fun closeIngress() { activeIngressToken = null; legacyIngress = false }
    @Synchronized fun captureIngress(): Ingress {
        val token = activeIngressToken
        return Ingress(++ingressSequence, token, token?.let { gateSnapshot(it) }, legacyIngress)
    }
    @Synchronized fun captureAndEnqueue(enqueue: (Ingress) -> Unit) { enqueue(captureIngress()) }

    data class GateSnapshot(
        val hostVisitToken: Long,
        val gateGeneration: Long,
        val allowed: Boolean,
        val closedSyncGeneration: Long,
        val relayedRevision: Long?,
    )

    @Synchronized fun begin(token: Long) {
        hostToken = token
        activeIngressToken = null
        legacyIngress = false
        latest = null
        pending = null
        relayedRevision = null
        closedRelayGeneration = null
        closedRelayRevision = null
    }

    @Synchronized fun end(token: Long) {
        if (hostToken != token) return
        if (activeIngressToken == token) activeIngressToken = null
        hostToken = null
        latest = null
        pending = null
        // A native call that has already started must still finish before
        // another pump operation starts, even across host cycles.
        relayedRevision = null
        closedRelayGeneration = null
        closedRelayRevision = null
    }

    @Synchronized fun register(snapshot: Snapshot, resync: Boolean = false): Registration {
        if (snapshot.hostVisitToken != hostToken) return Registration.DROPPED
        val current = latest
        if (current != null && snapshot.revision < current.revision) return Registration.STALE
        if (current != null && snapshot.revision > current.revision &&
            (snapshot.closedSyncGeneration < current.closedSyncGeneration ||
                snapshot.gateGeneration < current.gateGeneration)) return Registration.CONFLICT
        if (current != null && snapshot.revision == current.revision && snapshot != current) {
            return Registration.CONFLICT
        }
        if (current != null && snapshot.revision == current.revision) {
            if (inFlight == snapshot) {
                if (resync) pending = snapshot
                return Registration.QUEUED
            }
            if (pending == snapshot) return Registration.QUEUED
            if (relayedRevision == snapshot.revision && !resync) return Registration.QUEUED
        }
        latest = snapshot
        pending = snapshot
        return Registration.QUEUED
    }

    @Synchronized fun takeNext(): Snapshot? {
        if (inFlight != null) return null
        // Each pump attempt receives a distinct identity even for a resync of
        // an identical revision. A duplicate old completion cannot finish it.
        val next = pending?.copy() ?: return null
        if (next.hostVisitToken != hostToken || latest != next) {
            pending = null
            return null
        }
        pending = null
        inFlight = next
        return next
    }

    @Synchronized fun wasRelayed(snapshot: Snapshot): Boolean =
        hostToken == snapshot.hostVisitToken && latest == snapshot &&
            relayedRevision == snapshot.revision

    /** Read on the same serialized boundary as registration and relay. */
    @Synchronized fun gateSnapshot(token: Long): GateSnapshot? {
        val state = latest ?: return null
        if (hostToken != token || state.hostVisitToken != token) return null
        val proof = closedRelayRevision.takeIf { closedRelayGeneration == state.closedSyncGeneration }
        return GateSnapshot(token, state.gateGeneration, state.canAcceptStart && proof != null,
            state.closedSyncGeneration, proof)
    }

    @Synchronized fun complete(snapshot: Snapshot, success: Boolean) {
        if (inFlight !== snapshot) return
        inFlight = null
        if (success && !snapshot.enabled && hostToken == snapshot.hostVisitToken &&
            latest?.closedSyncGeneration == snapshot.closedSyncGeneration) {
            closedRelayGeneration = snapshot.closedSyncGeneration
            closedRelayRevision = maxOf(closedRelayRevision ?: snapshot.revision, snapshot.revision)
        }
        if (hostToken != snapshot.hostVisitToken || latest != snapshot) return
        if (success) {
            relayedRevision = snapshot.revision
        } else if (pending == null) {
            pending = snapshot
        }
    }
}

/** Both calls must return successfully; a partial send is not a relay proof. */
internal object UnityAvailabilityRelay {
    fun send(enabled: Boolean, state: String, toggle: String, relay: (String) -> Unit): Boolean {
        val first = if (enabled) state else toggle
        val second = if (enabled) toggle else state
        return try {
            relay(first)
            relay(second)
            true
        } catch (_: Throwable) {
            false
        }
    }
}

internal object UnityAvailabilityPump {
    data class Result(val snapshot: UnityAvailabilityState.Snapshot, val success: Boolean)

    fun run(state: UnityAvailabilityState, canRelay: Boolean, relay: (String) -> Unit): Result? {
        if (!canRelay) return null
        val snapshot = state.takeNext() ?: return null
        val success = UnityAvailabilityRelay.send(
            snapshot.enabled, snapshot.bluetoothState, snapshot.bluetoothToggle, relay,
        )
        state.complete(snapshot, success)
        return Result(snapshot, success)
    }
}

internal object UnityHostEventFactory {
    fun hostState(visit: UnityVisitRegistry.Visit, canRelay: Boolean): Map<String, Any> = mapOf(
        "type" to "hostState",
        "entryOperationId" to visit.entryOperationId,
        "hostVisitToken" to visit.token,
        "canRelay" to canRelay,
    )

    fun relayResult(
        visit: UnityVisitRegistry.Visit,
        snapshot: UnityAvailabilityState.Snapshot,
        attempt: Long,
        success: Boolean,
    ): Map<String, Any> = mapOf(
        "type" to if (success) "relayCompleted" else "relayFailed",
        "entryOperationId" to visit.entryOperationId,
        "hostVisitToken" to snapshot.hostVisitToken,
        "availabilityRevision" to snapshot.revision,
        "attemptId" to attempt,
        "closedSyncGeneration" to snapshot.closedSyncGeneration,
    )
}
