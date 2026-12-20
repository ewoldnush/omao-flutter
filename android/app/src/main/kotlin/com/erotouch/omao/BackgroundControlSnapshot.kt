package com.erotouch.omao

internal fun backgroundControlConnectionLabel(status: String): String? = when (status) {
    "connecting" -> "连接中"
    "disconnecting" -> "断开中"
    "disconnected" -> "未连接"
    else -> null
}

internal fun backgroundControlSuppressStopStatus(product: BackgroundControlProduct): Boolean =
    product.connectionStatus == "connected" && product.disabledReason == "outputStopping"

/** Validated wire data; no device control or Android view ownership lives here. */
internal data class BackgroundControlSnapshot(
    val sessionGeneration: Int,
    val activationGeneration: Int,
    val products: List<BackgroundControlProduct>,
) {
    companion object {
        fun parse(value: Any?): BackgroundControlSnapshot {
            val map = value as? Map<*, *> ?: invalid()
            val session = map.int("sessionGeneration", 0)
            val activation = map.int("activationGeneration", 1)
            val products = (map["products"] as? List<*>)?.map { BackgroundControlProduct.parse(it) }
                ?: invalid()
            require(products.isNotEmpty() && products.map { it.productId }.toSet().size == products.size)
            return BackgroundControlSnapshot(session, activation, products)
        }
    }
}

internal data class BackgroundControlProduct(
    val productId: String,
    val displayName: String,
    val connectionStatus: String,
    val logicalDeviceId: String?,
    val connectionSessionId: Int?,
    val canControl: Boolean,
    val disabledReason: String?,
    val channels: List<BackgroundControlChannel>,
) {
    companion object {
        fun parse(value: Any?): BackgroundControlProduct {
            val map = value as? Map<*, *> ?: invalid()
            val id = map.enumValue("productId", setOf("omao_one", "omao_mio"))
            val name = map.string("displayName")
            val status = map.enumValue("connectionStatus", setOf("connected", "connecting", "disconnecting", "disconnected"))
            val logical = map.nullableString("logicalDeviceId")
            val session = map.nullableInt("connectionSessionId", 1)
            val canControl = map["canControl"] as? Boolean ?: invalid()
            val reason = map.nullableEnumValue("disabledReason", setOf("connectionNotReady", "contextLoading", "contextFailed", "outputStopping", "targetUnavailable", "productConflict", "controlStateNotAligned"))
            val channels = (map["channels"] as? List<*>)?.map { BackgroundControlChannel.parse(it) } ?: invalid()
            require(channels.map { it.channel }.toSet().size == channels.size)
            require(id != "omao_mio" || channels.all { it.channel == "vibration" })
            require(canControl == (reason == null))
            if (status == "connected") {
                require(logical != null && session != null)
            } else {
                require(logical == null && session == null && channels.isEmpty() && !canControl)
            }
            return BackgroundControlProduct(id, name, status, logical, session, canControl, reason, channels)
        }
    }
}

internal data class BackgroundControlChannel(
    val channel: String,
    val intensity: Int,
    val level: String,
    val controlStatus: String,
    val controlReason: String?,
) {
    companion object {
        fun parse(value: Any?): BackgroundControlChannel {
            val map = value as? Map<*, *> ?: invalid()
            val channel = map.enumValue("channel", setOf("swing", "vibration"))
            val intensity = map.int("intensity", 0)
            require(intensity <= 100)
            val level = map.enumValue("level", setOf("off", "weak", "medium", "strong"))
            val expectedLevel = when (intensity) { 0 -> "off"; in 1..33 -> "weak"; in 34..66 -> "medium"; else -> "strong" }
            require(level == expectedLevel)
            val status = map.enumValue("controlStatus", setOf("idle", "requesting", "granted", "preempted", "rejected", "unavailable"))
            val reason = map.nullableEnumValue("controlReason", setOf("targetUnavailable", "outputDomainUnavailable", "policyRejected", "safetyStopFailed", "replaced", "productConflict", "connectionLost", "sessionReplaced", "outputWriteFailed"))
            require(reason == null || status != "requesting" && status != "granted")
            return BackgroundControlChannel(channel, intensity, level, status, reason)
        }
    }
}

private fun invalid(): Nothing = throw IllegalArgumentException("Invalid background control snapshot")
private fun Map<*, *>.int(key: String, minimum: Int): Int =
    (this[key] as? Int)?.takeIf { it >= minimum } ?: invalid()
private fun Map<*, *>.nullableInt(key: String, minimum: Int): Int? =
    if (containsKey(key) && this[key] == null) null else int(key, minimum)
private fun Map<*, *>.string(key: String): String =
    (this[key] as? String)?.takeIf { it.isNotBlank() } ?: invalid()
private fun Map<*, *>.nullableString(key: String): String? =
    if (containsKey(key) && this[key] == null) null else string(key)
private fun Map<*, *>.enumValue(key: String, values: Set<String>): String =
    string(key).takeIf { it in values } ?: invalid()
private fun Map<*, *>.nullableEnumValue(key: String, values: Set<String>): String? =
    if (containsKey(key) && this[key] == null) null else enumValue(key, values)
