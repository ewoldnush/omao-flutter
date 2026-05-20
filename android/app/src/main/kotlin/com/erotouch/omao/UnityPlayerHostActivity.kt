package com.erotouch.omao

import android.os.Bundle
import android.util.Log
import com.unity3d.player.UnityPlayer
import com.unity3d.player.UnityPlayerActivity

class UnityPlayerHostActivity : UnityPlayerActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        UnityChannelHost.bindUnityActivity(
            activity = this,
            relay = ::relayFlutterMessageToUnity,
        )
    }

    override fun onResume() {
        super.onResume()
        UnityChannelHost.onUnityActivityResumed(this)
    }

    override fun onPause() {
        UnityChannelHost.onUnityActivityPaused(this)
        super.onPause()
    }

    override fun onDestroy() {
        UnityChannelHost.onUnityActivityDestroyed(this)
        super.onDestroy()
    }

    override fun onBackPressed() {
        UnityChannelHost.notifyUnityExitRequested()
        super.onBackPressed()
    }

    override fun onUnityPlayerUnloaded() {
        UnityChannelHost.notifyUnityExitRequested()
        super.onUnityPlayerUnloaded()
    }

    override fun onUnityPlayerQuitted() {
        UnityChannelHost.notifyUnityExitRequested()
        super.onUnityPlayerQuitted()
    }

    private fun relayFlutterMessageToUnity(json: String) {
        runOnUiThread {
            try {
                UnityPlayer.UnitySendMessage(
                    flutterBridgeGameObject,
                    flutterBridgeMethod,
                    json,
                )
            } catch (error: Throwable) {
                Log.e(tag, "Failed to forward Flutter message into Unity", error)
                throw error
            }
        }
    }

    private companion object {
        private const val tag = "UnityPlayerHostActivity"
        private const val flutterBridgeGameObject = "FlutterBridge"
        private const val flutterBridgeMethod = "OnFlutterMessage"
    }
}
