package com.erotouch.omao

import android.app.Application
import android.util.Log
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Pre-warms and caches the Flutter engine for the app process lifetime so that
 * Unity -> Flutter messages still work while [MainActivity] is in the background.
 */
class OmaoApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        instance = this

        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                BackgroundControlHost.onProcessVisibilityChanged(true)
            }

            override fun onStop(owner: LifecycleOwner) {
                BackgroundControlHost.onProcessVisibilityChanged(false)
            }
        })

        // 必须在任何引擎创建前设置，测试下同样需要，
        // 这样 MainActivity 缓存的引擎才能被 audio_service 复用。
        AudioServicePlugin.setFlutterEngineId(MainActivity.FLUTTER_ENGINE_ID)

        // instrumentation 下必须让 MainActivity 自建引擎并跑 test_bundle 入口，
        // 否则预热引擎会抢先执行 Dart 入口，Patrol 的握手永远等不到。
        if (TestEnvironment.isInstrumentedTest) {
            Log.i(tag, "instrumented test detected: skip engine pre-warm")
            return
        }

        ensureFlutterEngineCached()
    }

    companion object {
        private const val tag = "OmaoApplication"

        @Volatile
        private var instance: OmaoApplication? = null

        fun ensureFlutterEngineCached(): FlutterEngine? {
            val cache = FlutterEngineCache.getInstance()
            cache.get(MainActivity.FLUTTER_ENGINE_ID)?.let { existing ->
                if (BuildConfig.DEBUG) Log.d(tag, "ensureFlutterEngineCached: reuse cached engine")
                return existing
            }

            // 测试期间再建一个引擎会重复执行 test_bundle 入口，直接放弃。
            if (TestEnvironment.isInstrumentedTest) {
                Log.i(tag, "ensureFlutterEngineCached: skipped under instrumented test")
                return null
            }

            val appContext = instance ?: run {
                Log.w(tag, "ensureFlutterEngineCached: application not ready")
                return null
            }

            if (BuildConfig.DEBUG) Log.d(tag, "ensureFlutterEngineCached: creating process-lifetime engine")
            val engine = FlutterEngine(appContext)
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint.createDefault(),
            )
            cache.put(MainActivity.FLUTTER_ENGINE_ID, engine)
            return engine
        }
    }
}
