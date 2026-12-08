package com.erotouch.omao

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BackgroundControlConnectionLabelTest {
    @Test fun `connection states have distinct product labels`() {
        assertEquals("连接中", backgroundControlConnectionLabel("connecting"))
        assertEquals("断开中", backgroundControlConnectionLabel("disconnecting"))
        assertEquals("未连接", backgroundControlConnectionLabel("disconnected"))
        assertNull(backgroundControlConnectionLabel("connected"))
    }
}
