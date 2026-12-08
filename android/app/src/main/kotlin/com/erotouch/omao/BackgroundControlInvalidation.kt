package com.erotouch.omao

/** Retire the identity before notifying Flutter, even if disabling the view fails. */
internal fun invalidateBackgroundControl(
    session: BackgroundControlSession,
    identity: BackgroundControlSession.Identity,
    cancelPending: () -> Unit,
    disable: () -> Unit,
    notify: () -> Unit,
): Boolean {
    if (!session.isAttached(identity)) return false
    session.beginClose(identity)
    cancelPending()
    try {
        disable()
    } catch (_: Exception) {
        // The identity is already closed; Flutter must still be told to clean up.
    }
    notify()
    return true
}
