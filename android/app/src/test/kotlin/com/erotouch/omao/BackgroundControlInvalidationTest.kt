package com.erotouch.omao

import org.junit.Assert.*
import org.junit.Test

class BackgroundControlInvalidationTest {
    @Test fun `failed view disable still reports once and rejects further clicks`() {
        val session = BackgroundControlSession()
        val identity = BackgroundControlSession.Identity(1, 1)
        val key = BackgroundControlSession.ChannelKey("omao_mio", "mio", 1, "vibration")
        assertTrue(session.beginShow(identity))
        assertTrue(session.attached(identity))
        assertNotNull(session.beginClick(identity, key))
        val events = mutableListOf<String>()
        assertTrue(invalidateBackgroundControl(
            session, identity,
            cancelPending = { events.add("cancel") },
            disable = {
                events.add("disable")
                assertFalse(session.isAttached(identity))
                assertNull(session.beginClick(identity, key))
                throw IllegalStateException("render failed")
            },
            notify = { events.add("notify") },
        ))
        assertEquals(listOf("cancel", "disable", "notify"), events)
        assertFalse(invalidateBackgroundControl(
            session, identity,
            cancelPending = { fail("duplicate cancellation") },
            disable = { fail("duplicate disable") },
            notify = { fail("duplicate notification") },
        ))
    }

    @Test fun `stale identity cannot invalidate current window`() {
        val session = BackgroundControlSession()
        val current = BackgroundControlSession.Identity(1, 2)
        assertTrue(session.beginShow(current))
        assertTrue(session.attached(current))
        assertFalse(invalidateBackgroundControl(
            session, BackgroundControlSession.Identity(1, 1),
            cancelPending = { fail("stale cancellation") },
            disable = { fail("stale disable") },
            notify = { fail("stale notification") },
        ))
        assertTrue(session.isAttached(current))
    }
}
