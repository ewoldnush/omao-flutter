package com.erotouch.omao

import android.content.Context
import android.graphics.PixelFormat
import android.os.Build
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.hypot

/**
 * 全局悬浮窗：小按钮吸附左右边缘，点击展开 view_layout 大面板。
 */
object FloatingControlManager {
    private var appContext: Context? = null
    private var floatingWindow: FloatingWindow? = null

    private var lastSwingStatus = "摇摆 关"
    private var lastVibrationStatus = "震动 关"
    private var lastIsConnected = false
    private var sessionGeneration: Int? = null
    private var invalidatedGeneration = -1

    fun init(context: Context) {
        appContext = context.applicationContext
    }

    fun showFloatingWindow(sessionGeneration: Int?): Boolean {
        if (!isGenerationAllowed(sessionGeneration)) return false
        val context = appContext ?: return false
        this.sessionGeneration = sessionGeneration
        if (floatingWindow == null) {
            floatingWindow = FloatingWindow(context)
        }
        floatingWindow?.show()
        floatingWindow?.updateUi(lastSwingStatus, lastVibrationStatus, lastIsConnected)
        return true
    }

    fun hideFloatingWindow() {
        floatingWindow?.destroy()
        floatingWindow = null
        sessionGeneration = null
    }

    fun currentSessionGeneration(): Int? = sessionGeneration

    fun invalidateSession(sessionGeneration: Int) {
        invalidatedGeneration = maxOf(invalidatedGeneration, sessionGeneration)
        if (this.sessionGeneration != null && this.sessionGeneration!! <= invalidatedGeneration) {
            hideFloatingWindow()
        }
    }

    fun canMoveAppToBackground(sessionGeneration: Int?): Boolean =
        isGenerationAllowed(sessionGeneration) && this.sessionGeneration == sessionGeneration

    fun canOpenAppFromFloating(): Boolean =
        sessionGeneration != null && isGenerationAllowed(sessionGeneration)

    fun syncFloatingUi(
        sessionGeneration: Int?,
        swingStatus: String,
        vibrationStatus: String,
        isConnected: Boolean,
    ): Boolean {
        if (!isGenerationAllowed(sessionGeneration) || this.sessionGeneration != sessionGeneration) {
            return false
        }
        lastSwingStatus = swingStatus
        lastVibrationStatus = vibrationStatus
        lastIsConnected = isConnected
        floatingWindow?.updateUi(swingStatus, vibrationStatus, isConnected)
        return true
    }

    private fun isGenerationAllowed(sessionGeneration: Int?): Boolean =
        sessionGeneration != null && sessionGeneration > invalidatedGeneration
}

class FloatingWindow(private val context: Context) {
    private val windowManager =
        context.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    private var floatView: ImageView? = null
    private var popupView: View? = null
    private var floatParams: WindowManager.LayoutParams? = null
    private var popupParams: WindowManager.LayoutParams? = null

    private var isSnappedLeft = false

    private var downX = 0f
    private var downY = 0f
    private var startX = 0f
    private var startY = 0f
    private var dragging = false

    private var popupDownX = 0f
    private var popupDownY = 0f
    private var popupStartX = 0f
    private var popupStartY = 0f
    private var popupDragging = false

    private var tvSwingStatus: TextView? = null
    private var tvVibrationStatus: TextView? = null
    private var ivStatus: View? = null
    private var lastSwingStatus = "摇摆 关"
    private var lastVibrationStatus = "震动 关"
    private var lastIsConnected = false

    fun show() {
        if (floatView == null) {
            floatView = createFloatButton()
            floatParams = createParams().apply {
                y = dp(300)
            }
            val view = floatView!!
            view.measure(
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
            )
            floatParams!!.width = view.measuredWidth + 56
            floatParams!!.height = view.measuredHeight + 56
            // 初始化默认靠右吸附。
            floatParams!!.x = screenWidth - view.measuredWidth
            isSnappedLeft = false
            updateFloatBackground()
        }
        addToWindow(floatView!!, floatParams!!)
    }

    fun destroy() {
        removeFromWindow(floatView, floatParams)
        removeFromWindow(popupView, popupParams)
        floatView = null
        popupView = null
        tvSwingStatus = null
        tvVibrationStatus = null
        ivStatus = null
    }

    fun updateUi(swingStatus: String, vibrationStatus: String, isConnected: Boolean) {
        lastSwingStatus = swingStatus
        lastVibrationStatus = vibrationStatus
        lastIsConnected = isConnected
        applyCachedUi()
    }

    private fun applyCachedUi() {
        tvSwingStatus?.let { applyChannelStyle(it, lastSwingStatus) }
        tvVibrationStatus?.let { applyChannelStyle(it, lastVibrationStatus) }
        ivStatus?.setBackgroundResource(
            if (lastIsConnected) R.mipmap.icon_view_status_open else R.mipmap.icon_view_status_close,
        )
    }

    private fun applyChannelStyle(view: TextView, status: String) {
        val isOff = status.endsWith("关")
        view.text = status
        view.setBackgroundResource(if (isOff) R.drawable.bg_1 else R.drawable.bg_2)
        view.setTextColor(if (isOff) 0xFF000000.toInt() else 0xFFFFFFFF.toInt())
    }

    private fun createFloatButton(): ImageView = ImageView(context).apply {
        scaleType = ImageView.ScaleType.FIT_XY
        setImageResource(R.mipmap.icon_view_right)
        setOnTouchListener(::onFloatTouch)
    }

    private fun updateFloatBackground() {
        // 左侧吸附用 icon_view_left，右侧用 icon_view_right（需求文案两侧都写了 left，按素材区分）。
        floatView?.setImageResource(
            if (isSnappedLeft) R.mipmap.icon_view_left else R.mipmap.icon_view_right,
        )
    }

    private fun createPopupView(): View {
        val view = LayoutInflater.from(context).inflate(R.layout.view_layout, null)
        tvSwingStatus = view.findViewById(R.id.tv_swing_status)
        tvVibrationStatus = view.findViewById(R.id.tv_vibration_status)
        ivStatus = view.findViewById(R.id.iv_status)

        view.findViewById<TextView>(R.id.tv_open_app).setOnClickListener {
            // 打开 App、关闭悬浮框；底部开关由 Flutter 侧同步关闭。
            BackgroundControlHost.notifyOpenAppFromFloating()
            destroy()
        }
        view.findViewById<TextView>(R.id.tv_swing_status).setOnClickListener {
            cycleChannel(isSwing = true)
        }
        view.findViewById<TextView>(R.id.tv_vibration_status).setOnClickListener {
            cycleChannel(isSwing = false)
        }
        view.findViewById<LinearLayout>(R.id.ll_back).setOnClickListener {
            collapse()
        }
        view.setOnTouchListener(::onPopupTouch)
        view.findViewById<View>(R.id.view_title).setOnTouchListener(::onPopupTouch)

        applyCachedUi()
        return view
    }

    private fun cycleChannel(isSwing: Boolean) {
        // 蓝牙断开时点击摇摆/震动档位无效，不改强度。
        if (!lastIsConnected) {
            return
        }
        val current = if (isSwing) lastSwingStatus else lastVibrationStatus
        val next = nextStatus(current, isSwing)
        val intensity = statusToIntensity(next)
        if (isSwing) {
            lastSwingStatus = next
        } else {
            lastVibrationStatus = next
        }
        applyCachedUi()
        BackgroundControlHost.notifyChannelLevel(
            if (isSwing) "swing" else "vibration",
            intensity,
        )
    }

    private fun nextStatus(current: String, isSwing: Boolean): String {
        val prefix = if (isSwing) "摇摆" else "震动"
        return when {
            current.endsWith("关") -> "$prefix 弱"
            current.endsWith("弱") -> "$prefix 中"
            current.endsWith("中") -> "$prefix 强"
            else -> "$prefix 关"
        }
    }

    private fun statusToIntensity(status: String): Int = when {
        status.endsWith("弱") -> 33
        status.endsWith("中") -> 66
        status.endsWith("强") -> 100
        else -> 0
    }

    private fun expand() {
        val popup = popupView ?: createPopupView().also { popupView = it }
        applyCachedUi()
        popup.measure(
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val popupWidth = popup.measuredWidth
        val popupHeight = popup.measuredHeight
        val maxX = (screenWidth - popupWidth).coerceAtLeast(0)
        val maxY = (screenHeight - popupHeight).coerceAtLeast(0)
        val params = createParams().apply {
            x = (floatParams?.x ?: 0).coerceIn(0, maxX)
            y = (floatParams?.y ?: dp(300)).coerceIn(0, maxY)
        }
        popupParams = params
        removeFromWindow(floatView, floatParams)
        addToWindow(popup, params)
    }

    private fun collapse() {
        val float = floatView ?: return
        val params = floatParams ?: return
        removeFromWindow(popupView, popupParams)
        addToWindow(float, params)
    }

    private fun createParams(): WindowManager.LayoutParams =
        WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayLayoutType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
        }

    private fun overlayLayoutType(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            WindowManager.LayoutParams.TYPE_PHONE
        }

    private fun addToWindow(view: View, params: WindowManager.LayoutParams) {
        try {
            windowManager.addView(view, params)
        } catch (_: Exception) {
        }
    }

    private fun removeFromWindow(view: View?, params: WindowManager.LayoutParams?) {
        if (view == null) return
        try {
            windowManager.removeView(view)
        } catch (_: Exception) {
        }
    }

    private fun onFloatTouch(v: View, event: MotionEvent): Boolean {
        val params = floatParams ?: return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.rawX
                downY = event.rawY
                startX = params.x.toFloat()
                startY = params.y.toFloat()
                dragging = false
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = event.rawX - downX
                val dy = event.rawY - downY
                if (!dragging &&
                    hypot(dx, dy) > ViewConfiguration.get(context).scaledTouchSlop
                ) {
                    dragging = true
                }
                if (dragging) {
                    params.x = (startX + dx).toInt()
                    params.y = (startY + dy).toInt()
                        .coerceIn(0, (screenHeight - v.height).coerceAtLeast(0))
                    windowManager.updateViewLayout(v, params)
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                if (dragging) {
                    snapToEdge(v)
                } else {
                    expand()
                }
                return true
            }
        }
        return false
    }

    private fun onPopupTouch(v: View, event: MotionEvent): Boolean {
        val params = popupParams ?: return false
        val popup = popupView ?: return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                popupDownX = event.rawX
                popupDownY = event.rawY
                popupStartX = params.x.toFloat()
                popupStartY = params.y.toFloat()
                popupDragging = false
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = event.rawX - popupDownX
                val dy = event.rawY - popupDownY
                if (!popupDragging &&
                    hypot(dx, dy) > ViewConfiguration.get(context).scaledTouchSlop
                ) {
                    popupDragging = true
                }
                if (popupDragging) {
                    val maxX = (screenWidth - popup.width).coerceAtLeast(0)
                    val maxY = (screenHeight - popup.height).coerceAtLeast(0)
                    params.x = (popupStartX + dx).toInt().coerceIn(0, maxX)
                    params.y = (popupStartY + dy).toInt().coerceIn(0, maxY)
                    windowManager.updateViewLayout(popup, params)
                }
                return true
            }
            MotionEvent.ACTION_UP -> return true
        }
        return false
    }

    private fun snapToEdge(view: View) {
        val params = floatParams ?: return
        val viewWidth = view.width
        val centerX = params.x + viewWidth / 2f
        isSnappedLeft = centerX <= screenWidth / 2f
        params.x = if (isSnappedLeft) 0 else screenWidth - viewWidth
        params.y = params.y.coerceIn(0, (screenHeight - view.height).coerceAtLeast(0))
        windowManager.updateViewLayout(view, params)
        updateFloatBackground()
    }

    private val screenWidth: Int
        get() = context.resources.displayMetrics.widthPixels
    private val screenHeight: Int
        get() = context.resources.displayMetrics.heightPixels

    private fun dp(value: Int): Int =
        (value * context.resources.displayMetrics.density).toInt()
}
