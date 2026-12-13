package com.erotouch.omao

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Test

class UnityAvailabilityStateTest {
    @Test fun pauseRequiresFreshClosedRelayBeforeIngressReopens() {
        val state = UnityAvailabilityState()
        state.begin(1); state.activateIngress(1)
        state.register(snapshot(1)); state.complete(state.takeNext()!!, true)
        state.register(snapshot(2, true))
        assertTrue(state.gateSnapshot(1)!!.allowed)
        state.suspendIngress()
        assertFalse(state.captureIngress().gate!!.allowed)
        state.resumeIngress()
        assertFalse(state.gateSnapshot(1)!!.allowed)
        val close = snapshot(3).copy(closedSyncGeneration = 2, gateGeneration = 2)
        state.register(close); state.complete(state.takeNext()!!, true)
        state.register(snapshot(4, true).copy(closedSyncGeneration = 2, gateGeneration = 2))
        assertTrue(state.gateSnapshot(1)!!.allowed)
    }
    @Test
    fun oldCloseCompletionCannotProveNewCloseGeneration() {
        val state = UnityAvailabilityState()
        state.begin(1)
        state.activateIngress(1)
        state.register(snapshot(1))
        val oldClose = state.takeNext()!!
        val newOpen = snapshot(2, true).copy(closedSyncGeneration = 2, gateGeneration = 2)
        state.register(newOpen)
        state.complete(oldClose, true)
        assertFalse(state.gateSnapshot(1)!!.allowed)
        assertNull(state.gateSnapshot(1)!!.relayedRevision)
        val attempt = state.takeNext()!!
        state.complete(attempt, true)
        assertFalse(state.gateSnapshot(1)!!.allowed)
        val newClose = snapshot(3).copy(closedSyncGeneration = 2, gateGeneration = 2)
        state.register(newClose)
        state.complete(state.takeNext()!!, true)
        state.register(newOpen.copy(revision = 4))
        assertTrue(state.gateSnapshot(1)!!.allowed)
        assertEquals(3L, state.gateSnapshot(1)!!.relayedRevision)
    }

    @Test
    fun delayedOpenCompletionCannotReplaceNewerClose() {
        val state = UnityAvailabilityState()
        val sent = mutableListOf<String>()
        state.begin(1)
        state.activateIngress(1)
        state.register(snapshot(1, true))
        val oldOpen = state.takeNext()!!
        val latestClose = snapshot(2).copy(gateGeneration = 2)
        state.register(latestClose)
        state.complete(oldOpen, true)
        assertEquals(UnityAvailabilityState.Registration.STALE, state.register(snapshot(1, true)))
        assertFalse(state.gateSnapshot(1)!!.allowed)
        val outcome = UnityAvailabilityPump.run(state, true) { sent.add(it) }!!
        assertEquals(latestClose, outcome.snapshot)
        assertEquals(listOf("false", "state"), sent)
        assertNull(state.takeNext())
        assertFalse(state.gateSnapshot(1)!!.allowed)
    }

    @Test
    fun exitIngressKeepsOldHostEvidenceAfterReplacement() {
        val state = UnityAvailabilityState()
        state.begin(1)
        state.activateIngress(1)
        state.register(snapshot(1))
        state.complete(state.takeNext()!!, true)
        state.register(snapshot(2, true))
        val exit = state.captureIngress()
        state.end(1)
        state.begin(2)
        state.activateIngress(2)
        val current = state.captureIngress()
        assertEquals(1L, exit.evidence()?.get("hostVisitToken"))
        assertEquals(true, exit.evidence()?.get("allowedAtIngress"))
        assertEquals(2L, current.evidence()?.get("hostVisitToken"))
        assertEquals(false, current.evidence()?.get("allowedAtIngress"))
        assertTrue(exit.sequence < current.sequence)
    }

    @Test
    fun alternatingUpdatesWhileRelayBlockedKeepOnlyFinalClose() {
        val state = UnityAvailabilityState()
        state.begin(1)
        state.register(snapshot(1, true))
        val inFlight = state.takeNext()!!
        for (revision in 2L..1001L) state.register(snapshot(revision, revision % 2L == 1L))
        val finalClose = snapshot(1002)
        state.register(finalClose)
        assertNull(state.takeNext())
        state.complete(inFlight, true)
        assertEquals(finalClose, state.takeNext())
        assertNull(state.takeNext())
    }

    @Test
    fun ingressKeepsReceiptEvidenceAcrossGateChangesAndHostReplacement() {
        val state = UnityAvailabilityState()
        assertNull(state.captureIngress().evidence())
        state.begin(1)
        assertNull(state.captureIngress().evidence()) // reserved is not shown
        state.activateIngress(1)
        val beforeState = state.captureIngress()
        assertEquals(false, beforeState.evidence()?.get("allowedAtIngress"))
        assertNull(beforeState.evidence()?.get("gateGeneration"))
        val closed = snapshot(1)
        state.register(closed)
        val attempt = state.takeNext()!!
        val beforeRelay = state.captureIngress()
        state.complete(attempt, true)
        state.register(snapshot(2, true))
        val afterRelay = state.captureIngress()
        assertEquals(false, beforeRelay.evidence()?.get("allowedAtIngress"))
        assertNull(beforeRelay.evidence()?.get("relayedRevision"))
        assertEquals(true, afterRelay.evidence()?.get("allowedAtIngress"))
        assertEquals(1L, afterRelay.evidence()?.get("relayedRevision"))
        assertTrue(beforeRelay.sequence < afterRelay.sequence)
        state.end(1)
        state.begin(2)
        state.activateIngress(2)
        assertEquals(1L, afterRelay.evidence()?.get("hostVisitToken"))
        assertEquals(2L, state.captureIngress().evidence()?.get("hostVisitToken"))
        state.closeIngress()
        assertNull(state.captureIngress().evidence())
        assertEquals(true, afterRelay.evidence()?.get("allowedAtIngress"))
    }
    @Test
    fun delayedPumpRelaysOnlyLatestStateAfterHostBecomesAvailable() {
        val state = UnityAvailabilityState()
        val calls = mutableListOf<String>()
        state.begin(1)
        state.register(snapshot(1, true))
        assertNull(UnityAvailabilityPump.run(state, false) { calls.add(it) })
        state.register(snapshot(2))
        val outcome = UnityAvailabilityPump.run(state, true) { calls.add(it) }!!
        assertEquals(snapshot(2), outcome.snapshot)
        assertTrue(outcome.success)
        assertEquals(listOf("false", "state"), calls)
        assertNull(UnityAvailabilityPump.run(state, true) { calls.add(it) })
    }
    @Test
    fun gateRequiresCompletedCloseForMatchingSynchronizationGeneration() {
        val state = UnityAvailabilityState()
        state.begin(1)
        val closed = snapshot(1)
        state.register(closed)
        val inFlight = state.takeNext()!!
        val opened = snapshot(2, true)
        state.register(opened)
        assertEquals(false, state.gateSnapshot(1)?.allowed)
        state.complete(inFlight, true)
        assertEquals(true, state.gateSnapshot(1)?.allowed)
        assertEquals(1L, state.gateSnapshot(1)?.relayedRevision)
        state.register(snapshot(3, true).copy(closedSyncGeneration = 2))
        assertEquals(false, state.gateSnapshot(1)?.allowed)
        assertNull(state.gateSnapshot(1)?.relayedRevision)
        assertEquals(UnityAvailabilityState.Registration.CONFLICT,
            state.register(snapshot(4, true).copy(closedSyncGeneration = 1)))
    }
    @Test
    fun hostEvidenceRequiresMatchingResumedActivityAndRuntime() {
        assertEquals(false, UnityHostEvidence.presented(2, 2, 1, true, true))
        assertEquals(false, UnityHostEvidence.presented(2, 2, 2, false, true))
        assertEquals(false, UnityHostEvidence.presented(2, 2, 2, true, false))
        assertEquals(true, UnityHostEvidence.presented(2, 2, 2, true, true))
        assertEquals(false, UnityHostEvidence.canRelay(false, 2, 2, true))
        assertEquals(false, UnityHostEvidence.canRelay(true, 2, 1, true))
        assertEquals(false, UnityHostEvidence.canRelay(true, 2, 2, false))
        assertEquals(true, UnityHostEvidence.canRelay(true, 2, 2, true))
    }
    @Test
    fun retainedActivityRequiresCurrentVisitAndReadyEvidenceAfterReuse() {
        // A retained Activity can be rebound to visit 2 while ready still
        // belongs to visit 1. Neither its old pause nor old ready is proof.
        assertFalse(UnityHostEvidence.presented(2, 2, 1, true, true))
        assertTrue(UnityHostEvidence.presented(2, 2, 2, true, true))
        assertFalse(UnityHostEvidence.canRelay(true, 2, 1, true))
        assertTrue(UnityHostEvidence.canRelay(true, 2, 2, true))
        assertFalse(UnityHostEvidence.presented(2, 2, 2, false, true))
    }
    @Test
    fun hostEventsRetainOriginalVisitAndRelayIdentity() {
        val visit = UnityVisitRegistry.Visit("1:2:3", 1)
        assertEquals(mapOf("type" to "hostState", "entryOperationId" to "1:2:3",
            "hostVisitToken" to 1L, "hostPresented" to false,
            "hostStateRevision" to 4L, "canRelay" to false),
            UnityHostEventFactory.hostState(visit, false, false, 4L))
        assertEquals(mapOf("type" to "relayFailed", "entryOperationId" to "1:2:3",
            "hostVisitToken" to 1L, "availabilityRevision" to 4L,
            "attemptId" to 5L, "closedSyncGeneration" to 1L),
            UnityHostEventFactory.relayResult(visit, snapshot(4), 5, false))
    }
    @Test
    fun relayUsesRequiredOrderForEnablingAndClosing() {
        val calls = mutableListOf<String>()
        assertTrue(UnityAvailabilityRelay.send(true, "state", "toggle") { calls.add(it) })
        assertEquals(listOf("state", "toggle"), calls)
        calls.clear()
        assertTrue(UnityAvailabilityRelay.send(false, "state", "toggle") { calls.add(it) })
        assertEquals(listOf("toggle", "state"), calls)
    }

    @Test
    fun relayFailureNeverReportsCompleteStatePair() {
        val calls = mutableListOf<String>()
        assertFalse(UnityAvailabilityRelay.send(false, "state", "toggle") {
            calls.add(it)
            if (it == "state") error("second call failed")
        })
        assertEquals(listOf("toggle", "state"), calls)
        calls.clear()
        assertFalse(UnityAvailabilityRelay.send(true, "state", "toggle") {
            calls.add(it)
            error("first call failed")
        })
        assertEquals(listOf("state"), calls)
    }
    private fun snapshot(revision: Long, enabled: Boolean = false) =
        UnityAvailabilityState.Snapshot(
            hostVisitToken = 1,
            revision = revision,
            closedSyncGeneration = 1,
            gateGeneration = 1,
            canAcceptStart = enabled,
            enabled = enabled,
            bluetoothState = "state",
            bluetoothToggle = if (enabled) "true" else "false",
        )

    @Test
    fun latestRevisionReplacesPendingAndRejectsLateOlderState() {
        val state = UnityAvailabilityState()
        state.begin(1)
        assertEquals(UnityAvailabilityState.Registration.QUEUED, state.register(snapshot(1, true)))
        assertEquals(UnityAvailabilityState.Registration.QUEUED, state.register(snapshot(2)))
        assertEquals(UnityAvailabilityState.Registration.STALE, state.register(snapshot(1, true)))
        assertEquals(snapshot(2), state.takeNext())
        assertNull(state.takeNext())
    }

    @Test
    fun sameRevisionCannotChangeItsGateOrPayload() {
        val state = UnityAvailabilityState()
        state.begin(1)
        assertEquals(UnityAvailabilityState.Registration.QUEUED, state.register(snapshot(1)))
        assertEquals(UnityAvailabilityState.Registration.CONFLICT, state.register(snapshot(1, true)))
        assertEquals(snapshot(1), state.takeNext())
    }

    @Test
    fun oldInFlightMustFinishBeforeNewVisitCanRelay() {
        val state = UnityAvailabilityState()
        state.begin(1)
        state.register(snapshot(1))
        val old = state.takeNext()!!
        state.end(1)
        state.begin(2)
        val next = snapshot(1).copy(hostVisitToken = 2)
        state.register(next)
        assertNull(state.takeNext())
        state.complete(old, true)
        assertEquals(next, state.takeNext())
    }

    @Test
    fun relayedRevisionIsIdempotentUntilExplicitResync() {
        val state = UnityAvailabilityState()
        val value = snapshot(1)
        state.begin(1)
        state.register(value)
        val sent = state.takeNext()!!
        state.complete(sent, true)
        assertEquals(true, state.wasRelayed(value))
        state.register(value)
        assertNull(state.takeNext())
        state.register(value, resync = true)
        assertEquals(value, state.takeNext())
    }

    @Test
    fun failedOldRelayCannotReplaceNewerPendingState() {
        val state = UnityAvailabilityState()
        state.begin(1)
        state.register(snapshot(1))
        val old = state.takeNext()!!
        state.register(snapshot(2))
        state.complete(old, false)
        assertEquals(snapshot(2), state.takeNext())
    }

    @Test
    fun repeatedResyncWhileRelayingCoalescesToOneFollowup() {
        val state = UnityAvailabilityState()
        val value = snapshot(1)
        state.begin(1)
        state.register(value)
        val first = state.takeNext()!!
        state.register(value, resync = true)
        state.register(value, resync = true)
        assertNull(state.takeNext())
        state.complete(first, true)
        val followup = state.takeNext()!!
        assertEquals(value, followup)
        state.complete(followup, true)
        assertNull(state.takeNext())
    }

    @Test
    fun failedCurrentRelayRemainsPendingWithoutChangingEvidence() {
        val state = UnityAvailabilityState()
        val value = snapshot(1)
        state.begin(1)
        state.register(value)
        val attempt = state.takeNext()!!
        state.complete(attempt, false)
        assertEquals(false, state.wasRelayed(value))
        assertEquals(value, state.takeNext())
    }

    @Test
    fun inactiveOrDifferentHostCannotRegisterState() {
        val state = UnityAvailabilityState()
        assertEquals(UnityAvailabilityState.Registration.DROPPED, state.register(snapshot(1)))
        state.begin(2)
        assertEquals(UnityAvailabilityState.Registration.DROPPED, state.register(snapshot(1)))
        assertNull(state.takeNext())
        state.end(2)
        assertEquals(UnityAvailabilityState.Registration.DROPPED, state.register(snapshot(1)))
    }

    @Test
    fun sameRevisionRejectsCloseGenerationAndGateChanges() {
        val state = UnityAvailabilityState()
        val value = snapshot(1)
        state.begin(1)
        state.register(value)
        assertEquals(UnityAvailabilityState.Registration.CONFLICT,
            state.register(value.copy(closedSyncGeneration = 2)))
        assertEquals(UnityAvailabilityState.Registration.CONFLICT,
            state.register(value.copy(gateGeneration = 2)))
        assertEquals(value, state.takeNext())
    }

    @Test
    fun oldHostTerminationDoesNotClearNewPendingState() {
        val state = UnityAvailabilityState()
        state.begin(1)
        state.register(snapshot(1))
        val old = state.takeNext()!!
        state.begin(2)
        assertFalse(state.ownsHost(1))
        assertTrue(state.ownsHost(2))
        val next = snapshot(1).copy(hostVisitToken = 2)
        state.register(next)
        state.end(1)
        state.complete(old, true)
        assertEquals(next, state.takeNext())
    }

    @Test
    fun manyUpdatesWhileRelayBlockedKeepOnlyLatestPending() {
        val state = UnityAvailabilityState()
        state.begin(1)
        state.register(snapshot(1))
        val old = state.takeNext()!!
        for (revision in 2L..1000L) state.register(snapshot(revision))
        assertNull(state.takeNext())
        state.complete(old, true)
        val latest = state.takeNext()!!
        assertEquals(snapshot(1000), latest)
        state.complete(latest, true)
        assertNull(state.takeNext())
        assertEquals(UnityAvailabilityState.Registration.STALE, state.register(snapshot(999)))
    }

    @Test
    fun duplicateOldCompletionCannotFinishIdenticalResyncAttempt() {
        val state = UnityAvailabilityState()
        val value = snapshot(1)
        state.begin(1)
        state.register(value)
        val first = state.takeNext()!!
        state.complete(first, true)
        state.register(value, resync = true)
        val second = state.takeNext()!!
        state.complete(first, false)
        assertNull(state.takeNext())
        state.complete(second, true)
        assertNull(state.takeNext())
        assertTrue(state.wasRelayed(value))
    }
}
