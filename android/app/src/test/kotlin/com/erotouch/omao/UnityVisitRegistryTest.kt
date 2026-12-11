package com.erotouch.omao

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertNotNull
import org.junit.Test

class UnityVisitRegistryTest {
    @Test
    fun reservedVisitHasStableTokenBeforeDisplayActivation() {
        val registry = UnityVisitRegistry()
        val reserved = registry.begin("1:1:1")
        assertNotNull(reserved)
        assertNull(registry.activeVisit())
        assertEquals(reserved, registry.pendingVisit())
        assertEquals(reserved, registry.begin("1:1:1"))
        assertEquals(reserved, registry.activate("1:1:1"))
    }

    @Test
    fun repeatedEntryKeepsTokenAcrossActivation() {
        val registry = UnityVisitRegistry()
        val first = registry.begin("1:1:1")
        assertEquals(first, registry.begin("1:1:1"))
        assertEquals(first, registry.activate("1:1:1"))
        assertEquals(first, registry.begin("1:1:1"))
        assertEquals(first, registry.activate("1:1:1"))
    }

    @Test
    fun oldCancellationDoesNotCancelNewVisit() {
        val registry = UnityVisitRegistry()
        val old = registry.begin("1:1:1")!!
        assertEquals(old, registry.activate("1:1:1"))
        val next = registry.begin("1:2:2")!!
        assertNotEquals(old.token, next.token)
        assertEquals(next, registry.activate("1:2:2"))
        assertEquals(UnityVisitRegistry.Cancellation.NONE, registry.cancel("1:1:1"))
        assertEquals(next, registry.activate("1:2:2"))
        assertNull(registry.begin("1:1:1"))
    }

    @Test
    fun cancelledPendingVisitCannotBeDisplayed() {
        val registry = UnityVisitRegistry()
        registry.begin("1:1:1")
        assertEquals(UnityVisitRegistry.Cancellation.PENDING, registry.cancel("1:1:1"))
        assertNull(registry.activate("1:1:1"))
        assertNull(registry.begin("1:1:1"))
        assertEquals(UnityVisitRegistry.Cancellation.NONE, registry.cancel("1:1:1"))
    }

    @Test
    fun staleAndMalformedEntriesCannotReplaceCurrent() {
        val registry = UnityVisitRegistry()
        val current = registry.begin("2:3:4")!!
        assertNull(registry.begin("2:4:3"))
        assertNull(registry.begin("2:4:4"))
        assertNull(registry.begin("bad-entry"))
        assertNull(registry.begin("0:4:5"))
        assertEquals(current, registry.activate("2:3:4"))
    }

    @Test
    fun cancellationBeforeLateBeginPreventsIssuingToken() {
        val registry = UnityVisitRegistry()
        assertEquals(UnityVisitRegistry.Cancellation.NONE, registry.cancel("1:1:1"))
        assertNull(registry.begin("1:1:1"))
        val next = registry.begin("1:2:2")!!
        assertEquals(next, registry.activate("1:2:2"))
    }

    @Test
    fun oldActiveCancellationPreservesNewPendingEntry() {
        val registry = UnityVisitRegistry()
        registry.begin("1:1:1")
        registry.activate("1:1:1")
        val pending = registry.begin("1:2:2")!!
        assertEquals(UnityVisitRegistry.Cancellation.ACTIVE, registry.cancel("1:1:1"))
        assertEquals(pending, registry.activate("1:2:2"))
    }
}
