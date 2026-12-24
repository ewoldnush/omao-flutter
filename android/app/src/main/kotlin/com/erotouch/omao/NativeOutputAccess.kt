package com.erotouch.omao

/** Borrows a directory descriptor only for a registered owned native task. */
internal object NativeOutputAccess {
    init {
        System.loadLibrary("omao_import_fs")
    }

    external fun acquire(token: Long): Int
    external fun prepareWork(token: Long): Boolean
    external fun acquireWork(token: Long): Int
    external fun declareOutput(token: Long, name: String): Boolean
    external fun release(token: Long, fd: Int): Boolean
}
