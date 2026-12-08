package com.erotouch.omao

/** Tracks expected removal separately from an unexpected root-view detach. */
internal class BackgroundControlAttachmentGuard {
    var isAdded: Boolean = false
        private set
    private var removing = false
    private var reported = false

    fun markAdded() { isAdded = true }
    fun beginRemoval() { removing = true }
    fun endRemoval(success: Boolean) {
        removing = false
        if (success) isAdded = false
    }
    fun unexpectedDetach(interactive: Boolean): Boolean {
        if (!isAdded || removing || !interactive || reported) return false
        reported = true
        return true
    }
}
