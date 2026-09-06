package com.erotouch.omao

import android.util.Log

/**
 * 识别当前进程是否由 Android instrumentation 启动。
 *
 * Patrol 运行时，测试 APK 的 runner 会与被测应用加载在同一进程中；普通应用
 * 启动时则不存在这些类。主工程据此跳过预热 FlutterEngine，确保 Patrol 能执行
 * `test_bundle.dart` 的入口。
 */
object TestEnvironment {
    private const val tag = "TestEnvironment"

    private val instrumentationRunnerClasses = listOf(
        "pl.leancode.patrol.PatrolJUnitRunner",
        "androidx.test.runner.AndroidJUnitRunner",
    )

    val isInstrumentedTest: Boolean by lazy {
        val runner = instrumentationRunnerClasses.firstOrNull { className ->
            runCatching {
                Class.forName(className, false, TestEnvironment::class.java.classLoader)
            }.isSuccess
        }
        val instrumented = runner != null
        Log.i(tag, "isInstrumentedTest=$instrumented${runner?.let { ", runner=$it" } ?: ""}")
        instrumented
    }
}
