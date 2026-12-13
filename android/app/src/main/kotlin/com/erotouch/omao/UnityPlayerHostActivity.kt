package com.erotouch.omao

import android.app.Activity
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Window
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import com.unity3d.player.IUnityPlayerLifecycleEvents
import com.unity3d.player.UnityPlayer

class UnityPlayerHostActivity : Activity(), IUnityPlayerLifecycleEvents {
    private lateinit var unityPlayer: UnityPlayer
    private var returningToFlutter = false
    private var destroyingUnity = false
    private var unityPlayerDestroyed = false
    private var resumed = false
    private var predictiveBackCallback: OnBackInvokedCallback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        super.onCreate(savedInstanceState)
        Log.i(tag, "UnityEntry onCreate activity=${hashCode()}")
        registerPredictiveBackCallback()

        // Bind the exact visit before UnityPlayer can emit its first ready event.
        UnityChannelHost.bindUnityActivity(
            activity = this,
            relay = ::relayFlutterMessageToUnity,
            entryOperationId = intent.getStringExtra(UnityChannelHost.entryIntentKey),
            visitToken = intent.takeIf { it.hasExtra(UnityChannelHost.tokenIntentKey) }
                ?.getLongExtra(UnityChannelHost.tokenIntentKey, -1L),
        )

        Log.i(tag, "UnityEntry UnityPlayer construction start")
        unityPlayer = UnityPlayer(this, this)
        Log.i(tag, "UnityEntry UnityPlayer construction returned")
        setContentView(unityPlayer)
        unityPlayer.requestFocus()

    }

    override fun onResume() {
        super.onResume()
        Log.i(tag, "UnityEntry onResume activity=${hashCode()}")
        returningToFlutter = false
        resumed = true
        unityPlayer.onResume()
        UnityChannelHost.onUnityActivityResumed(this)
    }

    override fun onPause() {
        Log.i(tag, "UnityEntry onPause activity=${hashCode()}")
        resumed = false
        UnityChannelHost.onUnityActivityPaused(this)
        unityPlayer.onPause()
        super.onPause()
    }

    override fun onStart() {
        super.onStart()
        if (BuildConfig.DEBUG) Log.d(tag, "onStart activity=${hashCode()}")
        unityPlayer.onStart()
    }

    override fun onStop() {
        if (BuildConfig.DEBUG) Log.d(tag, "onStop activity=${hashCode()}")
        UnityChannelHost.onUnityActivityPaused(this)
        super.onStop()
        unityPlayer.onStop()
    }

    override fun onDestroy() {
        unregisterPredictiveBackCallback()
        if (BuildConfig.DEBUG) Log.d(
            tag,
            "onDestroy activity=${hashCode()} destroyingUnity=$destroyingUnity",
        )
        UnityChannelHost.onUnityActivityDestroyed(this)
        if (destroyingUnity) {
            destroyUnityPlayer()
        } else {
            if (BuildConfig.DEBUG) Log.d(tag, "skip destroyUnityPlayer after unload return")
        }
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Log.i(tag, "UnityEntry onNewIntent activity=${hashCode()}")
        setIntent(intent)
        unityPlayer.newIntent(intent)
        UnityChannelHost.bindUnityActivity(
            activity = this,
            relay = ::relayFlutterMessageToUnity,
            entryOperationId = intent.getStringExtra(UnityChannelHost.entryIntentKey),
            visitToken = intent.takeIf { it.hasExtra(UnityChannelHost.tokenIntentKey) }
                ?.getLongExtra(UnityChannelHost.tokenIntentKey, -1L),
        )
        if (resumed) UnityChannelHost.onUnityActivityResumed(this)
    }

    override fun onBackPressed() {
        if (BuildConfig.DEBUG) Log.d(tag, "onBackPressed")
        UnityChannelHost.notifyUnityExitRequested()
    }

    private fun registerPredictiveBackCallback() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val callback = OnBackInvokedCallback {
            // Android 13+ can otherwise bypass onBackPressed and invoke the
            // default Activity finish path, destroying the retained Unity host.
            if (BuildConfig.DEBUG) Log.d(tag, "onBackInvoked return to Flutter")
            UnityChannelHost.notifyUnityExitRequested()
        }
        predictiveBackCallback = callback
        onBackInvokedDispatcher.registerOnBackInvokedCallback(
            OnBackInvokedDispatcher.PRIORITY_DEFAULT,
            callback,
        )
    }

    private fun unregisterPredictiveBackCallback() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        predictiveBackCallback?.let { callback ->
            onBackInvokedDispatcher.unregisterOnBackInvokedCallback(callback)
        }
        predictiveBackCallback = null
    }

    override fun onUnityPlayerUnloaded() {
        if (BuildConfig.DEBUG) Log.d(tag, "onUnityPlayerUnloaded")
        UnityChannelHost.onUnityRuntimeLost(this)
        returnToFlutter()
    }

    override fun onUnityPlayerQuitted() {
        if (BuildConfig.DEBUG) Log.d(tag, "onUnityPlayerQuitted")
        UnityChannelHost.onUnityRuntimeLost(this)
        if (!destroyingUnity) {
            UnityChannelHost.notifyUnityExitRequested()
        }
    }

    override fun onLowMemory() {
        super.onLowMemory()
        unityPlayer.lowMemory()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level == TRIM_MEMORY_RUNNING_CRITICAL) {
            unityPlayer.lowMemory()
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        unityPlayer.configurationChanged(newConfig)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        unityPlayer.windowFocusChanged(hasFocus)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_MULTIPLE) {
            return unityPlayer.injectEvent(event)
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK) {
            if (BuildConfig.DEBUG) Log.d(tag, "onKeyUp BACK")
            UnityChannelHost.notifyUnityExitRequested()
            return true
        }
        return unityPlayer.injectEvent(event)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK) {
            if (BuildConfig.DEBUG) Log.d(tag, "onKeyDown BACK")
            return true
        }
        return unityPlayer.injectEvent(event)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        return unityPlayer.injectEvent(event)
    }

    override fun onGenericMotionEvent(event: MotionEvent): Boolean {
        return unityPlayer.injectEvent(event)
    }

    fun returnToFlutter() {
        runOnUiThread {
            if (returningToFlutter || isFinishing) {
                if (BuildConfig.DEBUG) Log.d(
                    tag,
                    "returnToFlutter ignored returning=$returningToFlutter finishing=$isFinishing",
                )
                return@runOnUiThread
            }
            returningToFlutter = true
            if (BuildConfig.DEBUG) Log.d(tag, "returnToFlutter bring Flutter to front")
            bringFlutterActivityToFront()
        }
    }

    fun destroyUnityAndFinish() {
        if (BuildConfig.DEBUG) Log.d(tag, "destroyUnityAndFinish")
        destroyingUnity = true
        try {
            unityPlayer.quit()
        } catch (error: Throwable) {
            Log.e(tag, "Failed to quit Unity player", error)
        }
        finish()
    }

    @Suppress("unused")
    fun onUnityMessage(json: String) {
        if (BuildConfig.DEBUG) Log.d(tag, "onUnityMessage from Unity length=${json.length}")
        UnityChannelHost.onUnityMessage(json)
    }

    private fun destroyUnityPlayer() {
        if (unityPlayerDestroyed) return
        unityPlayerDestroyed = true
        try {
            if (BuildConfig.DEBUG) Log.d(tag, "destroyUnityPlayer")
            unityPlayer.destroy()
        } catch (error: Throwable) {
            Log.e(tag, "Failed to destroy Unity player", error)
        }
    }

    private fun relayFlutterMessageToUnity(json: String) {
        check(android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) {
            "Unity relay must execute on the main thread"
        }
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

    private fun bringFlutterActivityToFront() {
        try {
            val intent = Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            if (BuildConfig.DEBUG) Log.d(tag, "bringFlutterActivityToFront")
            startActivity(intent)
        } catch (error: Throwable) {
            Log.e(tag, "Failed to bring Flutter activity to front", error)
        }
    }

    private companion object {
        private const val tag = "UnityPlayerHostActivity"
        private const val flutterBridgeGameObject = "FlutterBridge"
        private const val flutterBridgeMethod = "OnFlutterMessage"
    }
}
