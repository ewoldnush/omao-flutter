package com.erotouch.omao

import android.app.Application
import android.util.Log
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
        AudioServicePlugin.setFlutterEngineId(MainActivity.FLUTTER_ENGINE_ID)
        ensureFlutterEngineCached()
    }

    companion object {
        private const val tag = "OmaoApplication"

        @Volatile
        private var instance: OmaoApplication? = null

        fun ensureFlutterEngineCached(): FlutterEngine? {
            val cache = FlutterEngineCache.getInstance()
            cache.get(MainActivity.FLUTTER_ENGINE_ID)?.let { existing ->
                Log.d(tag, "ensureFlutterEngineCached: reuse cached engine")
                return existing
            }

            val appContext = instance ?: run {
                Log.w(tag, "ensureFlutterEngineCached: application not ready")
                return null
            }

            Log.d(tag, "ensureFlutterEngineCached: creating process-lifetime engine")
            val engine = FlutterEngine(appContext)
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint.createDefault(),
            )
            cache.put(MainActivity.FLUTTER_ENGINE_ID, engine)
            return engine
        }
    }
}
