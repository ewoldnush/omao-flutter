package com.erotouch.omao

/**
 * Identity and in-flight click state for the single multi-product window.
 * All calls are made on the Android main thread by the window host.
 */
internal class BackgroundControlSession {
    internal data class Identity(val session: Int, val activation: Int)
    internal data class ChannelKey(
        val product: String,
        val logicalDevice: String,
        val connectionSession: Int,
        val channel: String,
    )
    internal class Click internal constructor(
        val identity: Identity,
        val key: ChannelKey,
    )

    private enum class Phase { ATTACHING, ATTACHED, CLOSING }
    private var identity: Identity? = null
    private var phase: Phase? = null
    private var invalidatedSession = -1
    private var latestSession = -1
    private var latestActivation = 0
    private val pending = mutableMapOf<ChannelKey, Click>()

    /** Reserve an identity before attaching; retries of the same live identity are idempotent. */
    fun beginShow(next: Identity): Boolean {
        if (next.session < 0 || next.activation <= 0 || next.session <= invalidatedSession) return false
        val current = identity
        if (current != null) return current == next && phase != Phase.CLOSING
        if (next.session < latestSession ||
            (next.session == latestSession && next.activation <= latestActivation)
        ) return false
        latestSession = next.session
        latestActivation = next.activation
        identity = next
        phase = Phase.ATTACHING
        return true
    }

    fun attached(expected: Identity): Boolean {
        if (identity != expected || phase != Phase.ATTACHING) return false
        phase = Phase.ATTACHED
        return true
    }

    fun isAttached(expected: Identity): Boolean =
        identity == expected && phase == Phase.ATTACHED && expected.session > invalidatedSession

    fun attachedIdentity(): Identity? = identity?.takeIf { isAttached(it) }

    fun activeIdentity(): Identity? = identity?.takeIf {
        phase != Phase.CLOSING && it.session > invalidatedSession
    }

    /** Fence a delayed show after its corresponding close already completed. */
    fun closeBeforeShow(expected: Identity): Boolean {
        if (identity != null) return false
        if (expected.session > latestSession ||
            (expected.session == latestSession && expected.activation > latestActivation)
        ) {
            latestSession = expected.session
            latestActivation = expected.activation
        }
        return true
    }

    /** Closing disables clicks immediately but retains the identity until removal succeeds. */
    fun beginClose(expected: Identity): Boolean {
        if (identity == null) return true
        if (identity != expected) return false
        phase = Phase.CLOSING
        pending.clear()
        return true
    }

    fun closed(expected: Identity): Boolean {
        if (identity == null) return true
        if (identity != expected || phase != Phase.CLOSING) return false
        identity = null
        phase = null
        pending.clear()
        return true
    }

    /** Invalidating an account does not discard a window that still needs removal. */
    fun invalidate(session: Int) {
        require(session >= 0)
        invalidatedSession = maxOf(invalidatedSession, session)
        if (identity?.session?.let { it <= invalidatedSession } == true) {
            phase = Phase.CLOSING
            pending.clear()
        }
    }

    fun beginClick(expected: Identity, key: ChannelKey): Click? {
        if (!isAttached(expected) || pending.containsKey(key)) return null
        return Click(expected, key).also { pending[key] = it }
    }

    fun isClickPending(click: Click): Boolean =
        isAttached(click.identity) && pending[click.key] === click

    fun isChannelPending(key: ChannelKey): Boolean = pending.containsKey(key)

    fun failClick(click: Click): Boolean {
        if (!isClickPending(click)) return false
        phase = Phase.CLOSING
        pending.clear()
        return true
    }

    /** Only the exact call that acquired a lock may release it. */
    fun finishClick(click: Click): Boolean {
        if (!isAttached(click.identity) || pending[click.key] !== click) return false
        pending.remove(click.key)
        return true
    }

    /** Drop locks whose product connection disappeared or was replaced. */
    fun retainConnections(snapshot: BackgroundControlSnapshot) {
        if (!isAttached(Identity(snapshot.sessionGeneration, snapshot.activationGeneration))) return
        pending.entries.removeAll { (key, _) ->
            snapshot.products.none { product ->
                product.canControl && product.productId == key.product &&
                    product.logicalDeviceId == key.logicalDevice &&
                    product.connectionSessionId == key.connectionSession &&
                    product.channels.any { it.channel == key.channel }
            }
        }
    }
}
