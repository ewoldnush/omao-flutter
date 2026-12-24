import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

fun loadLocalProperty(key: String): String? {
    val localPropertiesFile = rootProject.file("local.properties")
    if (!localPropertiesFile.exists()) {
        return null
    }
    val properties = Properties()
    localPropertiesFile.inputStream().use { properties.load(it) }
    return properties.getProperty(key)?.trim()?.takeIf { it.isNotEmpty() }
}

val apkDistribution = System.getenv("APK_DISTRIBUTION") ?: "staging"
val targetApplicationId =
    System.getenv("TARGET_APPLICATION_ID") ?: "com.erotouch.omao.staging"
val appDisplayName = System.getenv("APP_DISPLAY_NAME") ?: "OMAO Staging"
val omaoVersionName = loadLocalProperty("omao.versionName")
val omaoVersionCode = loadLocalProperty("omao.versionCode")?.toIntOrNull()

android {
    namespace = "com.erotouch.omao"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    signingConfigs {
        create("releaseKeystore") {
            val storeFilePath = System.getenv("ANDROID_STORE_FILE")
            if (!storeFilePath.isNullOrBlank()) {
                storeFile = rootProject.file(storeFilePath)
                storePassword = System.getenv("ANDROID_STORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
            }
        }
    }

    defaultConfig {
        applicationId = targetApplicationId
        minSdk = maxOf(flutter.minSdkVersion, 22)
        targetSdk = flutter.targetSdkVersion
        versionCode = omaoVersionCode ?: 260101
        versionName = omaoVersionName ?: "0.0.0"
        resValue("string", "app_name", appDisplayName)
        manifestPlaceholders["applicationName"] = "com.erotouch.omao.OmaoApplication"
        testInstrumentationRunner = "pl.leancode.patrol.PatrolJUnitRunner"
    }

    // 不启用 ANDROIDX_TEST_ORCHESTRATOR：真机用例发现阶段的结果
    // 无法回报给 orchestrator 进程（Failure reporting to instrumentation watcher），
    // orchestrator 收不到清单后永久挂起。
    //
    // 代价：PatrolAppService 的 Completer 是一次性的，一个应用进程只能执行一个
    // Dart 用例，因此必须由外部为每个用例单独发起一次 instrumentation。

    buildTypes {
        release {
            signingConfig = if (apkDistribution == "release") {
                signingConfigs.getByName("releaseKeystore")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    implementation("androidx.lifecycle:lifecycle-process:2.8.7")
    implementation("com.google.mlkit:translate:17.0.3")
    implementation(fileTree("../unityLibrary") {
        include("unityLibrary-*.aar")
    })
    implementation(files("../unityLibrary/libs/TDAnalytics.aar"))
    implementation(files("../unityLibrary/libs/TDCore.aar"))
    implementation(files("../unityLibrary/libs/ThinkingSDK-thirdparty.aar"))
}

flutter {
    source = "../.."
}
