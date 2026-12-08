package com.erotouch.omao

/** Process-wide lifecycle fact, independent of the current window or Activity. */
internal class BackgroundControlProcessVisibility {
    var isForeground: Boolean? = null
        private set

    fun update(foreground: Boolean) {
        isForeground = foreground
    }
}
