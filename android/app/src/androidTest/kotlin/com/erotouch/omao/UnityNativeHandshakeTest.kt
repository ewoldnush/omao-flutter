package com.erotouch.omao

import android.test.InstrumentationTestCase
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Exercises the actual native method handler on an Android runtime. */
@Suppress("DEPRECATION")
class UnityNativeHandshakeTest : InstrumentationTestCase() {
    fun testHandshakeReturnsBeforeDisplayIsRequested() {
        val entry = "999999:1:1"
        val handshake = CapturedResult()
        UnityChannelHost.handleNativeMethodCall(
            MethodCall("beginUnityVisit", mapOf("entryOperationId" to entry)), handshake,
        )
        assertTrue("native handshake did not reply", handshake.done.await(2, TimeUnit.SECONDS))
        assertNull(handshake.errorCode)
        val payload = handshake.value as? Map<*, *>
        assertNotNull(payload)
        assertEquals(entry, payload?.get("entryOperationId"))
        assertTrue(payload?.get("hostVisitToken") is Long)
        assertEquals(false, payload?.get("canRelay"))

        val cancel = CapturedResult()
        UnityChannelHost.handleNativeMethodCall(
            MethodCall("cancelUnityVisit", mapOf("entryOperationId" to entry)), cancel,
        )
        assertTrue("native cancellation did not reply", cancel.done.await(2, TimeUnit.SECONDS))
        assertNull(cancel.errorCode)
    }

    private class CapturedResult : MethodChannel.Result {
        val done = CountDownLatch(1)
        var value: Any? = null
        var errorCode: String? = null
        override fun success(result: Any?) { value = result; done.countDown() }
        override fun error(code: String, message: String?, details: Any?) {
            errorCode = code
            done.countDown()
        }
        override fun notImplemented() { errorCode = "notImplemented"; done.countDown() }
    }
}
