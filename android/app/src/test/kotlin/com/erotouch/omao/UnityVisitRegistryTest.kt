package com.erotouch.omao

import org.junit.Assert.*
import org.junit.Test

class UnityVisitRegistryTest {
    @Test fun continuousVisitsKeepResultHistoryBounded() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        var first: UnityVisitRegistry.Visit? = null
        for (index in 1..10000) {
            val visit = registry.beginCurrent("1:$index:$index")!!
            if (first == null) first = visit
            registry.activate(visit.entryOperationId)
            registry.onUnityBound(visit.token)
            val incarnation = registry.snapshot().incarnation
            assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
                registry.advanceStoryScene(visit.entryOperationId, visit.token, incarnation, 1))
            assertEquals("started", registry.startStoryDispatch(visit.entryOperationId, visit.token, 1, 1, "payload"))
            registry.finishStoryDispatch("relayed")
            val terminal = registry.startTerminal(visit.entryOperationId, visit.token, false)!!
            registry.completeTerminal(terminal)
            assertEquals(UnityVisitRegistry.Cancellation.ACTIVE, registry.cancel(visit.entryOperationId))
            registry.onUnityPaused(visit.token)
            assertEquals("idle", registry.snapshot().status)
            assertTrue(registry.completedResultCount <= 32)
        }
        assertNull(registry.activeVisit())
        assertNull(registry.pendingVisit())
        assertNull(registry.beginCurrent(first!!.entryOperationId))
        assertEquals("invalid_host", registry.startStoryDispatch(first!!.entryOperationId, first!!.token, 1, 1, "payload"))
    }
    @Test fun oldDispatchKeepsSlotAcrossVisitReplacement() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val old = registry.beginCurrent("1:1:1")!!
        registry.activate(old.entryOperationId)
        registry.onUnityBound(old.token)
        assertEquals("started", registry.startStoryDispatch(old.entryOperationId, old.token, 1, 1, "old"))
        registry.cancel(old.entryOperationId)
        registry.onUnityPaused(old.token)
        val current = registry.beginCurrent("1:2:2")!!
        registry.activate(current.entryOperationId)
        assertEquals("invalid_host", registry.startStoryDispatch(old.entryOperationId, old.token, 1, 2, "old-late"))
        assertEquals("busy", registry.startStoryDispatch(current.entryOperationId, current.token, 0, 2, "new"))
        registry.finishStoryDispatch("unknown")
        assertEquals(current, registry.activeVisit())
        assertEquals("started", registry.startStoryDispatch(current.entryOperationId, current.token, 0, 2, "new"))
        registry.finishStoryDispatch("relayed")
        assertEquals("relayed", registry.startStoryDispatch(current.entryOperationId, current.token, 0, 2, "new"))
    }

    @Test fun checkpointProgressRemainsValidWhenSceneAdvances() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val visit = registry.beginCurrent("1:1:1")!!
        registry.activate(visit.entryOperationId)
        val incarnation = registry.snapshot().incarnation
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.advanceStoryScene(visit.entryOperationId, visit.token, incarnation, 1))
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.storyCatalogGate(visit.entryOperationId, visit.token, incarnation))
        assertEquals("started", registry.startStoryDispatch(visit.entryOperationId, visit.token, 0, 1, "checkpoint"))
        registry.finishStoryDispatch("relayed")
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.advanceStoryScene(visit.entryOperationId, visit.token, incarnation, 2))
        assertEquals(UnityVisitRegistry.SceneGate.STALE,
            registry.storySceneGate(visit.entryOperationId, visit.token, incarnation, 1))
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.storyCatalogGate(visit.entryOperationId, visit.token, incarnation))
        assertEquals("started", registry.startStoryDispatch(visit.entryOperationId, visit.token, 0, 2, "checkpoint-restore"))
        registry.finishStoryDispatch("relayed")
    }
    @Test fun catalogAndSceneShareWatermarkAndEnableProtectedData() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val visit = registry.beginCurrent("1:1:1")!!
        registry.activate(visit.entryOperationId)
        val incarnation = registry.snapshot().incarnation
        assertFalse(registry.requiresProtectedStoryData(visit.token))
        assertEquals(UnityVisitRegistry.SceneGate.INVALID_HOST,
            registry.storyCatalogGate(visit.entryOperationId, visit.token, "old-incarnation"))
        assertFalse(registry.requiresProtectedStoryData(visit.token))
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.storyCatalogGate(visit.entryOperationId, visit.token, incarnation))
        assertTrue(registry.requiresProtectedStoryData(visit.token))
        assertEquals("started", registry.startStoryDispatch(visit.entryOperationId, visit.token, 0, 4, "same"))
        registry.finishStoryDispatch("relayed")
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.advanceStoryScene(visit.entryOperationId, visit.token, incarnation, 1))
        assertEquals("identity_conflict", registry.startStoryDispatch(visit.entryOperationId, visit.token, 1, 4, "same"))
        assertEquals("retired_unknown", registry.startStoryDispatch(visit.entryOperationId, visit.token, 1, 3, "same"))
        assertEquals("started", registry.startStoryDispatch(visit.entryOperationId, visit.token, 1, 5, "same"))
        registry.finishStoryDispatch("relayed")
        registry.cancel(visit.entryOperationId)
        assertFalse(registry.requiresProtectedStoryData(visit.token))
    }
    @Test fun dispatchCacheIsBoundedAndNeverRepeatsRetiredOperations() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val visit = registry.beginCurrent("1:1:1")!!
        registry.activate(visit.entryOperationId)
        fun start(sequence: Long, digest: String = "digest") = registry.startStoryDispatch(
            visit.entryOperationId, visit.token, 1, sequence, digest)
        assertEquals("started", start(2))
        assertEquals("in_progress", start(2))
        assertEquals("identity_conflict", start(2, "other"))
        assertEquals("busy", start(3))
        registry.finishStoryDispatch("unknown")
        assertEquals("unknown", start(2))
        assertEquals("retired_unknown", start(1))
        for (sequence in 3L..33L) {
            assertEquals("started", start(sequence))
            registry.finishStoryDispatch("relayed")
        }
        assertEquals(32, registry.completedResultCount)
        assertEquals("unknown", start(2)) // 32 records: sequence 2 through 33
        assertEquals("started", start(34))
        registry.finishStoryDispatch("relayed")
        assertEquals("retired_unknown", start(2))
        assertEquals("started", start(Long.MAX_VALUE))
        registry.finishStoryDispatch("not_ready")
        assertEquals("not_ready", start(Long.MAX_VALUE))
        val terminal = registry.startTerminal(visit.entryOperationId, visit.token, true)!!
        assertEquals(UnityVisitRegistry.SceneGate.INVALID_HOST,
            registry.storySceneGate(visit.entryOperationId, visit.token, registry.snapshot().incarnation, 1))
        registry.completeTerminal(terminal)
        assertEquals(32, registry.completedResultCount)
        assertEquals("invalid_host", start(Long.MAX_VALUE))
    }

    @Test fun sceneGenerationIsMonotonicAndScopedToExactHost() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val first = registry.beginCurrent("1:1:1")!!
        val incarnation = registry.snapshot().incarnation
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.advanceStoryScene(first.entryOperationId, first.token, incarnation, 1))
        assertEquals(UnityVisitRegistry.SceneGate.INVALID_HOST,
            registry.storySceneGate(first.entryOperationId, first.token, incarnation, 1))
        registry.activate(first.entryOperationId)
        assertTrue(registry.claimStoryDispatch(first.entryOperationId, first.token, 2))
        assertFalse(registry.claimStoryDispatch(first.entryOperationId, first.token, 2))
        assertFalse(registry.claimStoryDispatch(first.entryOperationId, first.token, 1))
        assertFalse(registry.claimStoryDispatch(first.entryOperationId, first.token + 1, 3))
        assertTrue(registry.claimStoryDispatch(first.entryOperationId, first.token, 3))
        assertEquals(UnityVisitRegistry.SceneGate.REGISTERED,
            registry.advanceStoryScene(first.entryOperationId, first.token, incarnation, 2))
        assertEquals(UnityVisitRegistry.SceneGate.STALE,
            registry.advanceStoryScene(first.entryOperationId, first.token, incarnation, 1))
        assertEquals(UnityVisitRegistry.SceneGate.STALE,
            registry.storySceneGate(first.entryOperationId, first.token, incarnation, 1))
        assertEquals(UnityVisitRegistry.SceneGate.NOT_REGISTERED,
            registry.storySceneGate(first.entryOperationId, first.token, incarnation, 3))
        assertEquals(UnityVisitRegistry.SceneGate.INVALID_HOST,
            registry.advanceStoryScene(first.entryOperationId, first.token, "old", 3))
        registry.cancel(first.entryOperationId)
        assertEquals(UnityVisitRegistry.SceneGate.INVALID_HOST,
            registry.storySceneGate(first.entryOperationId, first.token, incarnation, 2))
    }
    private fun UnityVisitRegistry.beginCurrent(entry: String): UnityVisitRegistry.Visit? {
        val snapshot = snapshot()
        return begin(entry, snapshot.incarnation, snapshot.revision)
    }

    @Test fun admissionRechecksRevisionAndIncarnation() {
        val registry = UnityVisitRegistry()
        assertEquals("unknown", registry.snapshot().status)
        registry.onFlutterResumed(true)
        val idle = registry.snapshot()
        assertNull(registry.begin("1:1:1", "old-registry", idle.revision))
        val first = registry.begin("1:1:1", idle.incarnation, idle.revision)!!
        assertEquals(first, registry.begin("1:1:1", idle.incarnation, idle.revision))
        assertNull(registry.begin("1:2:2", idle.incarnation, idle.revision))
        assertEquals("occupied", registry.snapshot().status)
        assertEquals(first, registry.activate("1:1:1"))
        assertNull(registry.beginCurrent("1:2:2"))
    }

    @Test fun returningWaitsForMatchingLaunchPauseAndFlutterResume() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val first = registry.beginCurrent("1:1:1")!!
        registry.activate(first.entryOperationId)
        registry.cancel(first.entryOperationId)
        assertEquals("returning", registry.snapshot().status)
        registry.onFlutterResumed(true)
        assertNull(registry.beginCurrent("1:2:2"))
        registry.onUnityBound(first.token)
        registry.onUnityPaused(first.token + 1)
        assertEquals("returning", registry.snapshot().status)
        registry.onUnityPaused(first.token)
        assertEquals("idle", registry.snapshot().status)
        val next = registry.beginCurrent("1:2:2")!!
        assertEquals(UnityVisitRegistry.Cancellation.NONE, registry.cancel(first.entryOperationId))
        assertEquals(next, registry.activate(next.entryOperationId))
    }

    @Test fun cancelledOrRetiredEntryCannotReturn() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val old = registry.snapshot()
        registry.cancel("1:1:1")
        assertNull(registry.begin("1:1:1", old.incarnation, old.revision))
        assertNull(registry.beginCurrent("1:1:1"))
        assertNull(registry.beginCurrent("bad-entry"))
        assertNotNull(registry.beginCurrent("1:2:2"))
    }

    @Test fun legacyWindowMustReturnBeforeAdmission() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val legacy = registry.nextLegacyToken()!!
        registry.onUnityBound(null)
        assertNull(registry.beginCurrent("1:1:1"))
        registry.endActive(legacy)
        assertEquals("returning", registry.snapshot().status)
        registry.onUnityPaused(null)
        assertEquals("idle", registry.snapshot().status)
        assertNotNull(registry.beginCurrent("1:1:1"))
    }

    @Test fun terminalKeepsFirstDecisionAndRejectsDifferentToken() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val visit = registry.beginCurrent("1:1:1")!!
        registry.activate(visit.entryOperationId)
        assertNull(registry.startTerminal(visit.entryOperationId, visit.token + 1, true))
        val terminal = registry.startTerminal(visit.entryOperationId, visit.token, true)!!
        assertSame(terminal, registry.startTerminal(visit.entryOperationId, visit.token, false))
        assertTrue(terminal.notificationRequested)
        terminal.notification = "relayed"
        registry.completeTerminal(terminal)
        registry.cancel(visit.entryOperationId)
        assertSame(terminal, registry.startTerminal(visit.entryOperationId, visit.token, false))
        assertEquals("relayed", terminal.notification)
    }

    @Test fun admissionRejectsSnapshotAfterAnotherEntryReservesAndRetires() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val oldSnapshot = registry.snapshot()
        val old = registry.begin("1:1:1", oldSnapshot.incarnation, oldSnapshot.revision)!!
        assertEquals(UnityVisitRegistry.Cancellation.PENDING, registry.cancel(old.entryOperationId))
        val before = registry.snapshot()
        assertNull(registry.begin("1:2:2", oldSnapshot.incarnation, oldSnapshot.revision))
        assertEquals(before, registry.snapshot())
        assertNotNull(registry.begin("1:2:2", before.incarnation, before.revision))
        assertNull(registry.activate(old.entryOperationId))
    }

    @Test fun returningRequiresMatchingPauseAndResumeInEitherOrder() {
        for (flutterFirst in listOf(false, true)) {
            val registry = UnityVisitRegistry()
            registry.onFlutterResumed(true)
            val visit = registry.beginCurrent("1:1:1")!!
            registry.activate(visit.entryOperationId)
            registry.onFlutterResumed(false)
            registry.onUnityBound(visit.token)
            registry.onUnityResumed(visit.token)
            registry.cancel(visit.entryOperationId)
            registry.onUnityPaused(visit.token + 1)
            assertEquals("returning", registry.snapshot().status)
            if (flutterFirst) registry.onFlutterResumed(true) else registry.onUnityPaused(visit.token)
            assertEquals("returning", registry.snapshot().status)
            if (flutterFirst) registry.onUnityPaused(visit.token) else registry.onFlutterResumed(true)
            assertEquals("idle", registry.snapshot().status)
        }
    }

    @Test fun oldActivityCallbacksCannotAffectNewActiveVisit() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        val first = registry.beginCurrent("1:1:1")!!
        registry.activate(first.entryOperationId)
        registry.onUnityBound(first.token)
        registry.cancel(first.entryOperationId)
        registry.onUnityPaused(first.token)
        val second = registry.beginCurrent("1:2:2")!!
        registry.activate(second.entryOperationId)
        val before = registry.snapshot()
        registry.onUnityBound(first.token)
        registry.onUnityResumed(first.token)
        registry.onUnityPaused(first.token)
        registry.endActive(first.token)
        assertEquals(before, registry.snapshot())
        assertEquals(second, registry.activeVisit())
        assertNull(registry.startTerminal(first.entryOperationId, first.token, true))
    }

    @Test fun terminalCacheEvictsOldestWithoutRevivingRetiredEntries() {
        val registry = UnityVisitRegistry()
        registry.onFlutterResumed(true)
        var first: UnityVisitRegistry.Visit? = null
        for (i in 1..40) {
            val visit = registry.beginCurrent("1:$i:$i")!!
            if (i == 1) first = visit
            val result = registry.startTerminal(visit.entryOperationId, visit.token, false)!!
            registry.completeTerminal(result)
            registry.cancel(visit.entryOperationId)
        }
        assertNull(registry.terminal(first!!.entryOperationId))
        assertNull(registry.startTerminal(first.entryOperationId, first.token, true))
        assertNull(registry.beginCurrent(first.entryOperationId))
        assertNotNull(registry.terminal("1:9:9"))
        assertNotNull(registry.terminal("1:40:40"))
        assertEquals(32, (1..40).count { registry.terminal("1:$it:$it") != null })
    }

    @Test fun recreatedRegistryRejectsOldIncarnation() {
        val original = UnityVisitRegistry()
        val replacement = UnityVisitRegistry()
        original.onFlutterResumed(true)
        replacement.onFlutterResumed(true)
        val old = original.snapshot()
        val fresh = replacement.snapshot()
        assertNotEquals(old.incarnation, fresh.incarnation)
        assertNull(replacement.begin("1:1:1", old.incarnation, old.revision))
        assertEquals(fresh, replacement.snapshot())
    }
}
