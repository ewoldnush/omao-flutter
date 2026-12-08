package com.erotouch.omao

import org.junit.Assert.*
import org.junit.Test

class BackgroundControlAttachmentGuardTest {
    @Test fun `unexpected detach is reported once and intentional removal is ignored`() {
        val guard = BackgroundControlAttachmentGuard()
        assertFalse(guard.unexpectedDetach(true))
        guard.markAdded()
        assertTrue(guard.unexpectedDetach(true))
        assertFalse(guard.unexpectedDetach(true))
        guard.beginRemoval()
        assertFalse(guard.unexpectedDetach(true))
        guard.endRemoval(true)
        assertFalse(guard.isAdded)
    }

    @Test fun `failed removal keeps reference and suppresses detach during removal`() {
        val guard = BackgroundControlAttachmentGuard()
        guard.markAdded()
        guard.beginRemoval()
        assertFalse(guard.unexpectedDetach(true))
        guard.endRemoval(false)
        assertTrue(guard.isAdded)
        assertFalse(guard.unexpectedDetach(false))
        assertTrue(guard.unexpectedDetach(true))
    }
}
