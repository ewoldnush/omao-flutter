package com.erotouch.omao

import org.junit.Assert.*
import org.junit.Test

class BackgroundControlProcessVisibilityTest {
    @Test fun `background fact is retained before window is attached`() {
        val visibility = BackgroundControlProcessVisibility()
        assertNull(visibility.isForeground)
        visibility.update(false)
        assertEquals(false, visibility.isForeground)
        visibility.update(true)
        assertEquals(true, visibility.isForeground)
    }
}
