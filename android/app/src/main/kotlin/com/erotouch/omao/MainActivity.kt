package com.erotouch.omao

import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache

class MainActivity : AudioServiceActivity() {
    override fun getCachedEngineId(): String = FLUTTER_ENGINE_ID

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        FlutterEngineCache.getInstance().put(FLUTTER_ENGINE_ID, flutterEngine)
        super.configureFlutterEngine(flutterEngine)
        attachPlatformHosts(flutterEngine)
        Log.d(tag, "configureFlutterEngine engine=${flutterEngine.hashCode()}")
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    /**
     * Flutter 已无可回退路由时的兜底处理。
     *
     * 默认行为是 finish 掉本 Activity，但 UnityPlayerHostActivity 在用户进过剧情后会一直
     * 压在返回栈下方，finish 会让 Unity 重新显示。改为把整个 task 移到后台，返回栈保持
     * MainActivity 在栈顶，再次回到应用时仍停在 Flutter 页面。
     */
    override fun popSystemNavigator(): Boolean {
        val moved = moveTaskToBack(true)
        Log.d(tag, "popSystemNavigator moveTaskToBack=$moved")
        return moved
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // Keep the cached engine, MethodChannels, and Dart isolate alive while
        // UnityPlayerHostActivity is in the foreground.
        Log.d(tag, "cleanUpFlutterEngine skipped for cached engine")
    }

    @Suppress("unused")
    fun onUnityMessage(json: String) {
        Log.d(tag, "onUnityMessage fallback from Unity currentActivity: $json")
        UnityChannelHost.onUnityMessage(json)
    }

    private fun attachPlatformHosts(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        UnityChannelHost.attach(messenger = messenger, activity = this)
        MediaExtractionHost.attach(messenger = messenger)
        AudioArtworkHost.attach(messenger = messenger)
        AudioMetadataHost.attach(messenger = messenger)
        TextTranslationHost.attach(messenger = messenger)
        AudioAnalysisHost.attach(messenger = messenger)
        MediaStoreHost.attach(messenger = messenger, activity = this)
        BackgroundControlHost.attach(messenger = messenger, activity = this)
    }

    override fun onResume() {
        super.onResume()
        BackgroundControlHost.setActivity(this)
        BackgroundControlHost.onHostResume()
    }

    companion object {
        private const val tag = "MainActivity"
        const val FLUTTER_ENGINE_ID = "omao_engine"
    }
}
