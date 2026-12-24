package com.erotouch.omao

import android.content.Context
import android.os.Bundle
import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        Log.i(tag, "onCreate instrumentedTest=${TestEnvironment.isInstrumentedTest}")
        super.onCreate(savedInstanceState)
    }

    // instrumentation 下返回 null，让 FlutterActivity 自建引擎并执行
    // test_bundle 入口；正常启动仍复用进程级 omao_engine。
    override fun getCachedEngineId(): String? =
        if (TestEnvironment.isInstrumentedTest) null else FLUTTER_ENGINE_ID

    // AudioServiceActivity 会返回 audio_service 的共享引擎，绕过 getCachedEngineId。
    // 测试下必须让 FlutterActivity 自己建引擎，否则入口时机不受 Patrol 控制。
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        if (TestEnvironment.isInstrumentedTest) null else super.provideFlutterEngine(context)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // 必须在 super 之前入缓存：super 会注册插件，AudioServicePlugin 的
        // onAttachedToActivity 找不到缓存引擎时会另建一个并重复执行 Dart 入口。
        FlutterEngineCache.getInstance().put(FLUTTER_ENGINE_ID, flutterEngine)
        super.configureFlutterEngine(flutterEngine)
        attachPlatformHosts(flutterEngine)
        if (BuildConfig.DEBUG) Log.d(tag, "configureFlutterEngine engine=${flutterEngine.hashCode()}")
    }

    override fun shouldDestroyEngineWithHost(): Boolean = TestEnvironment.isInstrumentedTest

    /**
     * Flutter 已无可回退路由时的兜底处理。
     *
     * 默认行为是 finish 掉本 Activity，但 UnityPlayerHostActivity 在用户进过剧情后会一直
     * 压在返回栈下方，finish 会让 Unity 重新显示。改为把整个 task 移到后台，返回栈保持
     * MainActivity 在栈顶，再次回到应用时仍停在 Flutter 页面。
     */
    override fun popSystemNavigator(): Boolean {
        val moved = moveTaskToBack(true)
        if (BuildConfig.DEBUG) Log.d(tag, "popSystemNavigator moveTaskToBack=$moved")
        return moved
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (TestEnvironment.isInstrumentedTest) {
            FlutterEngineCache.getInstance().remove(FLUTTER_ENGINE_ID)
            super.cleanUpFlutterEngine(flutterEngine)
            return
        }
        // Keep the cached engine, MethodChannels, and Dart isolate alive while
        // UnityPlayerHostActivity is in the foreground.
        if (BuildConfig.DEBUG) Log.d(tag, "cleanUpFlutterEngine skipped for cached engine")
    }

    @Suppress("unused")
    fun onUnityMessage(json: String) {
        if (BuildConfig.DEBUG) Log.d(tag, "onUnityMessage fallback from Unity currentActivity length=${json.length}")
        UnityChannelHost.onUnityMessage(json)
    }

    private fun attachPlatformHosts(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        UnityChannelHost.attach(messenger = messenger, activity = this)
        MediaExtractionHost.attach(messenger = messenger)
        ImportSpaceHost.attach(messenger = messenger)
        AudioArtworkHost.attach(messenger = messenger)
        AudioMetadataHost.attach(messenger = messenger)
        TextTranslationHost.attach(messenger = messenger)
        AudioAnalysisHost.attach(messenger = messenger)
        MediaStoreHost.attach(messenger = messenger, activity = this)
        NotificationPermissionHost.attach(messenger = messenger, activity = this)
        BackgroundControlHost.attach(messenger = messenger, activity = this)
        RiskDeviceMetadataHost.attach(messenger = messenger)
    }

    override fun onResume() {
        super.onResume()
        UnityChannelHost.onFlutterActivityResumed(true)
        NotificationPermissionHost.setActivity(this)
        NotificationPermissionHost.onHostResume()
        BackgroundControlHost.setActivity(this)
        BackgroundControlHost.onHostResume()
    }

    override fun onPause() {
        UnityChannelHost.onFlutterActivityResumed(false)
        super.onPause()
    }

    companion object {
        private const val tag = "MainActivity"
        const val FLUTTER_ENGINE_ID = "omao_engine"
    }
}
