package com.erotouch.omao

import android.util.Log

/**
 * 识别当前进程是否由 Android instrumentation 启动。
 *
 * Patrol 运行时，AndroidX 会注册当前的 Instrumentation。不能只检查 runner
 * 类是否可加载：Patrol 依赖被打包进普通应用后，该检查也会错误命中，导致正式
 * 运行时走测试引擎生命周期。
 */
object TestEnvironment {
    private const val tag = "TestEnvironment"

    private val instrumentationRegistryClasses = listOf(
        "androidx.test.platform.app.InstrumentationRegistry",
        "androidx.test.InstrumentationRegistry",
    )

    val isInstrumentedTest: Boolean by lazy {
        val registry = instrumentationRegistryClasses.firstOrNull { className ->
            runCatching {
                val registryClass = Class.forName(
                    className,
                    false,
                    TestEnvironment::class.java.classLoader,
                )
                registryClass.getMethod("getInstrumentation").invoke(null)
            }.getOrNull() != null
        }
        val instrumented = registry != null
        Log.i(
            tag,
            "isInstrumentedTest=$instrumented" +
                (registry?.let { ", registry=$it" } ?: ""),
        )
        instrumented
    }
}
