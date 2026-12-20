package com.erotouch.omao

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundControlStopStatusTest {
    @Test fun `stopping snapshot is accepted and suppresses transient status`() {
        val product = BackgroundControlProduct.parse(mapOf(
            "productId" to "omao_mio", "displayName" to "MIO",
            "connectionStatus" to "connected", "logicalDeviceId" to "mio",
            "connectionSessionId" to 1, "canControl" to false,
            "disabledReason" to "outputStopping", "channels" to emptyList<Any>(),
        ))
        assertEquals("outputStopping", product.disabledReason)
        assertFalse(product.canControl)
        assertTrue(backgroundControlSuppressStopStatus(product))
        assertFalse(backgroundControlSuppressStopStatus(product.copy(disabledReason = "targetUnavailable")))
        assertFalse(backgroundControlSuppressStopStatus(product.copy(disabledReason = "productConflict")))
        assertFalse(backgroundControlSuppressStopStatus(product.copy(connectionStatus = "disconnected")))
    }
}
