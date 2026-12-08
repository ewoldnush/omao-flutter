package com.erotouch.omao

import org.junit.Assert.*
import org.junit.Test

class BackgroundControlSessionTest {
    private val first = BackgroundControlSession.Identity(1, 1)
    private val second = BackgroundControlSession.Identity(1, 2)
    private val swing = BackgroundControlSession.ChannelKey("omao_one", "one", 7, "swing")
    private val vibration = BackgroundControlSession.ChannelKey("omao_one", "one", 7, "vibration")

    @Test fun `visibility identity exists while attaching and is retired on close`() {
        val state = BackgroundControlSession()
        assertNull(state.activeIdentity())
        assertTrue(state.beginShow(first))
        assertEquals(first, state.activeIdentity())
        assertTrue(state.attached(first))
        assertEquals(first, state.activeIdentity())
        assertTrue(state.beginClose(first))
        assertNull(state.activeIdentity())
    }

    @Test fun `closing retains identity until removal and rejects old generations`() {
        val state = BackgroundControlSession()
        assertTrue(state.beginShow(first))
        assertTrue(state.attached(first))
        assertTrue(state.beginClose(first))
        assertFalse(state.beginShow(second))
        assertFalse(state.closed(second))
        assertTrue(state.closed(first))
        assertFalse(state.beginShow(first))
        assertTrue(state.beginShow(second))
    }

    @Test fun `only matching click completion unlocks and other channels stay available`() {
        val state = BackgroundControlSession()
        assertTrue(state.beginShow(first))
        assertTrue(state.attached(first))
        val old = state.beginClick(first, swing)!!
        assertNull(state.beginClick(first, swing))
        assertNotNull(state.beginClick(first, vibration))
        assertTrue(state.beginClose(first))
        assertTrue(state.closed(first))
        assertTrue(state.beginShow(second))
        assertTrue(state.attached(second))
        val current = state.beginClick(second, swing)!!
        assertFalse(state.finishClick(old))
        assertNull(state.beginClick(second, swing))
        assertTrue(state.finishClick(current))
        assertNotNull(state.beginClick(second, swing))
    }

    @Test fun `invalidated session stays closed until view cleanup`() {
        val state = BackgroundControlSession()
        assertTrue(state.beginShow(first))
        assertTrue(state.attached(first))
        state.invalidate(1)
        assertFalse(state.isAttached(first))
        assertFalse(state.beginShow(BackgroundControlSession.Identity(2, 1)))
        assertTrue(state.closed(first))
        assertFalse(state.beginShow(second))
        assertTrue(state.beginShow(BackgroundControlSession.Identity(2, 1)))
    }

    @Test fun `connection replacement releases only matching old locks`() {
        val state = BackgroundControlSession()
        assertTrue(state.beginShow(first))
        assertTrue(state.attached(first))
        val old = state.beginClick(first, swing)!!
        val product = BackgroundControlProduct(
            productId = "omao_one",
            displayName = "ONE",
            connectionStatus = "connected",
            logicalDeviceId = "one",
            connectionSessionId = 8,
            canControl = true,
            disabledReason = null,
            channels = listOf(BackgroundControlChannel("swing", 0, "off", "idle", null)),
        )
        state.retainConnections(BackgroundControlSnapshot(1, 1, listOf(product)))
        val replacement = swing.copy(connectionSession = 8)
        val current = state.beginClick(first, replacement)!!
        assertFalse(state.finishClick(old))
        assertNull(state.beginClick(first, replacement))
        assertTrue(state.finishClick(current))
    }

    @Test fun `failed click stops interactions and ignores delayed acknowledgement`() {
        val state = BackgroundControlSession()
        assertTrue(state.beginShow(first))
        assertTrue(state.attached(first))
        val click = state.beginClick(first, swing)!!
        assertTrue(state.failClick(click))
        assertFalse(state.finishClick(click))
        assertFalse(state.failClick(click))
        assertNull(state.beginClick(first, vibration))
        assertFalse(state.beginShow(second))
        assertTrue(state.closed(first))
        assertTrue(state.beginShow(second))
    }

    @Test fun `close before delayed show permanently fences that activation`() {
        val state = BackgroundControlSession()
        assertTrue(state.closeBeforeShow(first))
        assertFalse(state.beginShow(first))
        assertTrue(state.beginShow(second))
    }
}
