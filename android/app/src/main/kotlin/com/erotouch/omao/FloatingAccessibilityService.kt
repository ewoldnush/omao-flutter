package com.erotouch.omao

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.view.accessibility.AccessibilityEvent

/**
 * 无障碍服务：持有 TYPE_ACCESSIBILITY_OVERLAY 悬浮窗能力。
 * 显示/隐藏由 [FloatingControlManager] 按需控制，不在服务连接时自动弹出。
 */
class FloatingAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        FloatingControlManager.onServiceConnected(this)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // 本功能不需要监听具体无障碍事件。
    }

    override fun onInterrupt() {
    }

    override fun onUnbind(intent: Intent?): Boolean {
        FloatingControlManager.onServiceDisconnected()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        FloatingControlManager.onServiceDisconnected()
        super.onDestroy()
    }
}
