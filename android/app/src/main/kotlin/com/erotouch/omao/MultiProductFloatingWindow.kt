package com.erotouch.omao

import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.ImageView
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import android.widget.TextView
import kotlin.math.abs

/** One attached native view, reused as the compact button and product panel. */
internal class MultiProductFloatingWindow(
    private val context: Context,
    initial: BackgroundControlSnapshot,
    private val onClick: (BackgroundControlSnapshot, String, String, () -> Unit, () -> Unit) -> Unit,
    private val onOpenApp: () -> Unit,
    private val onWindowFailure: () -> Unit,
    private val onUnexpectedDetach: () -> Unit,
    private val canInteract: () -> Boolean,
) {
    private val manager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val root = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
    private val params = WindowManager.LayoutParams(
        WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.WRAP_CONTENT,
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else WindowManager.LayoutParams.TYPE_PHONE,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
        PixelFormat.TRANSLUCENT,
    ).apply { gravity = Gravity.TOP or Gravity.START; x = 0; y = dp(300) }
    private var snapshot = initial
    private val handler = Handler(Looper.getMainLooper())
    private val attachment = BackgroundControlAttachmentGuard()
    private var attachCompletion: ((Boolean) -> Unit)? = null
    private val attachTimeout = Runnable { finishAttach(false) }
    private val requestingSince = mutableMapOf<BackgroundControlSession.ChannelKey, Long>()
    private var expanded = false
    private var snappedLeft = false
    private var floatingY = 0
    private var interactive = true
    private var downX = 0f
    private var downY = 0f
    private var startX = 0
    private var startY = 0
    private var dragging = false

    val identity = BackgroundControlSession.Identity(initial.sessionGeneration, initial.activationGeneration)
    val attached: Boolean get() = root.isAttachedToWindow

    fun accepts(source: BackgroundControlSnapshot, productId: String, channelName: String): Boolean {
        if (!interactive || source.sessionGeneration != identity.session ||
            source.activationGeneration != identity.activation) return false
        val old = source.products.singleOrNull { it.productId == productId } ?: return false
        val current = snapshot.products.singleOrNull { it.productId == productId } ?: return false
        return current.canControl && current.connectionStatus == "connected" &&
            old.logicalDeviceId == current.logicalDeviceId &&
            old.connectionSessionId == current.connectionSessionId &&
            current.channels.any { it.channel == channelName }
    }

    fun currentProduct(productId: String): BackgroundControlProduct? =
        snapshot.products.singleOrNull { it.productId == productId }

    fun show(completion: (Boolean) -> Unit) {
        check(!attachment.isAdded && attachCompletion == null)
        attachCompletion = completion
        root.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                finishAttach(true)
            }

            override fun onViewDetachedFromWindow(view: View) {
                if (attachment.unexpectedDetach(interactive)) {
                    onUnexpectedDetach()
                }
            }
        })
        try {
            observeControlStatus()
            render()
            root.measure(
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
            )
            params.x = (context.resources.displayMetrics.widthPixels - root.measuredWidth).coerceAtLeast(0)
            params.y = params.y.coerceAtMost((context.resources.displayMetrics.heightPixels - root.measuredHeight).coerceAtLeast(0))
            render()
            manager.addView(root, params)
            attachment.markAdded()
            if (attached) finishAttach(true)
            else if (attachCompletion != null) handler.postDelayed(attachTimeout, 4_000)
        } catch (_: Exception) {
            finishAttach(false)
        }
    }

    private fun finishAttach(success: Boolean) {
        handler.removeCallbacks(attachTimeout)
        val callback = attachCompletion ?: return
        attachCompletion = null
        callback(success)
    }

    fun sync(value: BackgroundControlSnapshot) {
        check(attached && interactive)
        require(value.sessionGeneration == identity.session && value.activationGeneration == identity.activation)
        snapshot = value
        observeControlStatus()
        render()
    }

    fun disable() {
        interactive = false
        requestingSince.clear()
        try {
            render()
        } catch (_: Exception) {
            // The old controls are already fenced by interactive and session state.
        }
    }

    fun destroy() {
        interactive = false
        requestingSince.clear()
        if (attachment.isAdded) {
            attachment.beginRemoval()
            var removed = false
            try {
                try {
                    manager.removeViewImmediate(root)
                } catch (error: IllegalArgumentException) {
                    // The system may already have removed an unexpectedly detached view.
                    if (root.isAttachedToWindow) throw error
                }
                removed = true
            } finally {
                attachment.endRemoval(removed)
            }
        }
        check(!attached) { "Overlay remains attached" }
        handler.removeCallbacks(attachTimeout)
        val callback = attachCompletion
        attachCompletion = null
        if (callback != null) handler.post { callback(false) }
    }

    private fun render() {
        root.removeAllViews()
        root.setBackgroundColor(Color.TRANSPARENT)
        root.setPadding(0, 0, 0, 0)
        if (!expanded) {
            val button = ImageView(context).apply {
                scaleType = ImageView.ScaleType.FIT_XY
                setImageResource(if (snappedLeft) R.mipmap.icon_view_left else R.mipmap.icon_view_right)
                setOnTouchListener(::onDrag)
                setOnClickListener {
                    if (interactive && canInteract()) {
                        floatingY = params.y
                        expanded = true
                        render()
                    }
                }
            }
            root.addView(button)
            return
        }
        val body = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val products = snapshot.products.sortedBy { if (it.productId == "omao_one") 0 else 1 }
        for ((index, product) in products.withIndex()) {
            body.addView(productBlock(product, index == 0, index == products.lastIndex),
                LinearLayout.LayoutParams(dp(236), LinearLayout.LayoutParams.WRAP_CONTENT))
        }
        var blockHeight = 0
        for (index in 0 until body.childCount) {
            val block = body.getChildAt(index)
            block.measure(View.MeasureSpec.makeMeasureSpec(dp(236), View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
            blockHeight = maxOf(blockHeight, block.measuredHeight)
        }
        for (index in 0 until body.childCount) {
            body.getChildAt(index).minimumHeight = blockHeight
        }
        val scroll = object : ScrollView(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val limit = (resources.displayMetrics.heightPixels * 0.6).toInt()
                super.onMeasure(widthMeasureSpec, View.MeasureSpec.makeMeasureSpec(limit, View.MeasureSpec.AT_MOST))
            }
        }.apply {
            addView(body, ViewGroup.LayoutParams(dp(236), ViewGroup.LayoutParams.WRAP_CONTENT))
            isFillViewport = false
        }
        val viewportWidth = minOf(dp(236), context.resources.displayMetrics.widthPixels)
        val horizontal = HorizontalScrollView(context).apply {
            isHorizontalScrollBarEnabled = false
            addView(scroll, ViewGroup.LayoutParams(dp(236), ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        root.addView(horizontal, LinearLayout.LayoutParams(viewportWidth, LinearLayout.LayoutParams.WRAP_CONTENT))
        if (attached && interactive) {
            root.measure(
                View.MeasureSpec.makeMeasureSpec(viewportWidth, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(context.resources.displayMetrics.heightPixels, View.MeasureSpec.AT_MOST),
            )
            params.width = viewportWidth
            params.x = params.x.coerceIn(0, (context.resources.displayMetrics.widthPixels - root.measuredWidth).coerceAtLeast(0))
            params.y = params.y.coerceIn(0, (context.resources.displayMetrics.heightPixels - root.measuredHeight).coerceAtLeast(0))
            updatePosition()
        }
    }

    private fun productBlock(product: BackgroundControlProduct, showOpen: Boolean, showCollapse: Boolean): View {
        val item = LayoutInflater.from(context).inflate(R.layout.view_layout, null) as LinearLayout
        val connected = product.connectionStatus == "connected"
        val suffix = when {
            !connected -> " · " + (backgroundControlConnectionLabel(product.connectionStatus) ?: "未连接")
            !product.canControl -> " · " + when (product.disabledReason) {
                "contextLoading" -> "正在获取设备能力"
                "contextFailed" -> "设备能力暂不可用"
                "targetUnavailable" -> "设备暂不可控制"
                "productConflict" -> "设备连接冲突"
                "controlStateNotAligned" -> "控制状态同步中"
                else -> "设备连接尚未就绪"
            }
            else -> ""
        }
        item.findViewById<TextView>(R.id.view_title).apply {
            text = product.displayName
            maxLines = 1
            setOnTouchListener(::onDrag)
        }
        item.findViewById<View>(R.id.iv_status).setBackgroundResource(
            if (connected) R.mipmap.icon_view_status_open else R.mipmap.icon_view_status_close,
        )
        item.findViewById<TextView>(R.id.tv_open_app).apply {
            visibility = if (showOpen) View.VISIBLE else View.INVISIBLE
            setOnClickListener { if (interactive && canInteract()) onOpenApp() }
        }
        val problem = product.channels.firstOrNull {
            it.controlStatus == "rejected" || it.controlStatus == "unavailable" || it.controlStatus == "preempted"
        }
        val slowRequest = product.channels.any { channel ->
            val logical = product.logicalDeviceId
            val session = product.connectionSessionId
            val key = if (logical != null && session != null) BackgroundControlSession.ChannelKey(product.productId, logical, session, channel.channel) else null
            key != null && requestingSince[key]?.let { SystemClock.elapsedRealtime() - it >= 1_500 } == true
        }
        val statusText = if (backgroundControlSuppressStopStatus(product)) null
            else if (suffix.isNotEmpty()) suffix.removePrefix(" · ")
            else if (problem != null) controlReason(problem.controlReason)
            else if (slowRequest) "处理中" else null
        if (statusText != null) {
            item.addView(TextView(context).apply {
                text = statusText
                textSize = 11f
                setTextColor(Color.rgb(106, 83, 167))
                setPadding(0, dp(4), 0, 0)
            }, 1)
        }
        item.findViewById<View>(R.id.ll_back).apply {
            visibility = if (showCollapse) View.VISIBLE else View.INVISIBLE
            setOnClickListener { if (interactive && canInteract()) collapse() }
        }
        val swing = item.findViewById<TextView>(R.id.tv_swing_status)
        val vibration = item.findViewById<TextView>(R.id.tv_vibration_status)
        val row = swing.parent as LinearLayout
        row.gravity = Gravity.CENTER
        row.layoutParams = (row.layoutParams as LinearLayout.LayoutParams).apply {
            width = LinearLayout.LayoutParams.MATCH_PARENT
        }
        for (button in listOf(swing, vibration)) {
            button.layoutParams = (button.layoutParams as LinearLayout.LayoutParams).apply {
                width = dp(96)
                weight = 0f
            }
        }
        configureChannel(swing, product, "swing", "摇摆")
        configureChannel(vibration, product, "vibration", if (product.productId == "omao_mio") "吮吸" else "震动")
        if (product.productId == "omao_mio") {
            swing.visibility = View.GONE
            vibration.layoutParams = (vibration.layoutParams as LinearLayout.LayoutParams).apply {
                leftMargin = 0
                rightMargin = 0
            }
        }
        return item
    }

    private fun observeControlStatus() {
        val requesting = mutableSetOf<BackgroundControlSession.ChannelKey>()
        for (product in snapshot.products) {
            val logical = product.logicalDeviceId ?: continue
            val session = product.connectionSessionId ?: continue
            for (channel in product.channels) {
                if (channel.controlStatus != "requesting") continue
                val key = BackgroundControlSession.ChannelKey(product.productId, logical, session, channel.channel)
                requesting.add(key)
                if (!requestingSince.containsKey(key)) {
                    requestingSince[key] = SystemClock.elapsedRealtime()
                    handler.postDelayed({
                        if (attached && interactive && requestingSince.containsKey(key)) render()
                    }, 1_500)
                }
            }
        }
        requestingSince.keys.retainAll(requesting)
    }

    private fun controlReason(reason: String?): String = when (reason) {
        "targetUnavailable", "connectionLost", "sessionReplaced" -> "设备不可用"
        "outputDomainUnavailable" -> "控制通道不可用"
        "policyRejected" -> "控制请求被拒绝"
        "safetyStopFailed" -> "设备停止失败"
        "productConflict" -> "设备连接冲突"
        "outputWriteFailed" -> "设备写入失败"
        "replaced" -> "控制已切换"
        else -> "控制未生效"
    }

    private fun configureChannel(button: TextView, product: BackgroundControlProduct, name: String, caption: String) {
        val sourceSnapshot = snapshot
        val channel = product.channels.singleOrNull { it.channel == name }
        if (product.connectionStatus != "connected" || channel == null) {
            button.visibility = View.INVISIBLE
            button.setOnClickListener(null)
            return
        }
        val level = when (channel.level) { "off" -> "关"; "weak" -> "弱"; "medium" -> "中"; else -> "强" }
        val key = BackgroundControlSession.ChannelKey(
            product.productId, product.logicalDeviceId!!, product.connectionSessionId!!, channel.channel,
        )
        button.text = "$caption $level"
        button.setBackgroundResource(if (channel.level == "off") R.drawable.bg_1 else R.drawable.bg_2)
        button.setTextColor(if (channel.level == "off") Color.BLACK else Color.WHITE)
        button.isEnabled = interactive && product.canControl && !BackgroundControlHost.multiProductSession.isChannelPending(key)
        button.alpha = if (button.isEnabled) 1f else 0.45f
        button.setOnClickListener {
            if (!button.isEnabled) return@setOnClickListener
            onClick(sourceSnapshot, product.productId, channel.channel, { render() }, { disable() })
            render()
        }
    }

    private fun collapse() {
        expanded = false
        params.width = WindowManager.LayoutParams.WRAP_CONTENT
        render()
        root.measure(
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val metrics = context.resources.displayMetrics
        params.x = if (snappedLeft) 0 else (metrics.widthPixels - root.measuredWidth).coerceAtLeast(0)
        params.y = floatingY.coerceIn(0, (metrics.heightPixels - root.measuredHeight).coerceAtLeast(0))
        if (attached) updatePosition()
    }

    private fun onDrag(view: View, event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (!interactive || !canInteract()) return false
                downX = event.rawX; downY = event.rawY; startX = params.x; startY = params.y; dragging = false
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = event.rawX - downX; val dy = event.rawY - downY
                if (abs(dx) + abs(dy) > ViewConfiguration.get(context).scaledTouchSlop) dragging = true
                if (dragging && attached) {
                    params.x = (startX + dx.toInt()).coerceIn(0, (context.resources.displayMetrics.widthPixels - root.width).coerceAtLeast(0))
                    params.y = (startY + dy.toInt()).coerceIn(0, (context.resources.displayMetrics.heightPixels - root.height).coerceAtLeast(0))
                    updatePosition()
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                if (!dragging) view.performClick()
                else if (!expanded && attached) {
                    snappedLeft = params.x + root.width / 2 < context.resources.displayMetrics.widthPixels / 2
                    params.x = if (snappedLeft) 0
                    else (context.resources.displayMetrics.widthPixels - root.width).coerceAtLeast(0)
                    updatePosition()
                    (view as? ImageView)?.setImageResource(if (snappedLeft) R.mipmap.icon_view_left else R.mipmap.icon_view_right)
                }
                return true
            }
        }
        return false
    }

    private fun updatePosition() {
        try {
            manager.updateViewLayout(root, params)
        } catch (_: Exception) {
            onWindowFailure()
        }
    }

    private fun dp(value: Int): Int = (value * context.resources.displayMetrics.density).toInt()
}
