package com.erotouch.omao

import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        UnityChannelHost.attach(
            messenger = flutterEngine.dartExecutor.binaryMessenger,
            activity = this,
        )
        MediaExtractionHost.attach(
            messenger = flutterEngine.dartExecutor.binaryMessenger,
        )
        AudioArtworkHost.attach(
            messenger = flutterEngine.dartExecutor.binaryMessenger,
        )
        AudioMetadataHost.attach(
            messenger = flutterEngine.dartExecutor.binaryMessenger,
        )
        TextTranslationHost.attach(
            messenger = flutterEngine.dartExecutor.binaryMessenger,
        )
        AudioAnalysisHost.attach(
            messenger = flutterEngine.dartExecutor.binaryMessenger,
        )
        MediaStoreHost.attach(
            messenger = flutterEngine.dartExecutor.binaryMessenger,
            activity = this,
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        MediaStoreHost.detach()
        AudioAnalysisHost.detach()
        TextTranslationHost.detach()
        AudioMetadataHost.detach()
        AudioArtworkHost.detach()
        MediaExtractionHost.detach()
        UnityChannelHost.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Suppress("unused")
    fun onUnityMessage(json: String) {
        Log.d(tag, "onUnityMessage fallback from Unity currentActivity: $json")
        UnityChannelHost.onUnityMessage(json)
    }

    private companion object {
        private const val tag = "MainActivity"
    }
}
