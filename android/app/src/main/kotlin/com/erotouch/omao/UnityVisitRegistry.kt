package com.erotouch.omao

/** Accessed only from the host's main-thread serialization boundary. */
internal class UnityVisitRegistry {
    internal data class Visit(val entryOperationId: String, val token: Long)
    internal enum class Cancellation { NONE, PENDING, ACTIVE }

    private var nextToken = 0L
    private var pending: Visit? = null
    private var active: Visit? = null
    fun activeVisit(): Visit? = active
    fun pendingVisit(): Visit? = pending
    private var latestEntryGeneration = 0L

    private fun entryGeneration(entry: String): Long? {
        // Dart creates entry IDs as sessionGeneration:visitToken:entryGeneration.
        // The last component is app-lifetime monotonic, so a watermark prevents
        // any retired operation from being reissued without retaining a history.
        val parts = entry.split(':')
        if (parts.size != 3) return null
        val session = parts[0].toLongOrNull() ?: return null
        val visit = parts[1].toLongOrNull() ?: return null
        val generation = parts[2].toLongOrNull() ?: return null
        if (session <= 0 || visit <= 0 || generation <= 0) return null
        return generation
    }

    fun begin(entry: String): Visit? {
        val generation = entryGeneration(entry) ?: return null
        pending?.takeIf { it.entryOperationId == entry }?.let { return it }
        active?.takeIf { it.entryOperationId == entry }?.let { return it }
        if (generation <= latestEntryGeneration) return null
        latestEntryGeneration = generation
        return Visit(entry, ++nextToken).also { pending = it }
    }

    fun activate(entry: String): Visit? {
        active?.takeIf { it.entryOperationId == entry }?.let { return it }
        val next = pending?.takeIf { it.entryOperationId == entry } ?: return null
        pending = null
        active = next
        return next
    }

    fun cancel(entry: String): Cancellation {
        val generation = entryGeneration(entry) ?: return Cancellation.NONE
        if (generation > latestEntryGeneration) latestEntryGeneration = generation
        if (pending?.entryOperationId == entry) {
            pending = null
            return Cancellation.PENDING
        }
        if (active?.entryOperationId == entry) {
            active = null
            return Cancellation.ACTIVE
        }
        return Cancellation.NONE
    }

    fun endActive(token: Long?) {
        if (active?.token == token) active = null
    }

    fun nextLegacyToken(): Long {
        pending = null
        active = null
        return ++nextToken
    }

    fun clear() {
        pending = null
        active = null
    }
}
