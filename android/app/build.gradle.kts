plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val apkDistribution = System.getenv("APK_DISTRIBUTION") ?: "staging"
val targetApplicationId =
    System.getenv("TARGET_APPLICATION_ID") ?: "com.erotouch.omao.staging"
val appDisplayName = System.getenv("APP_DISPLAY_NAME") ?: "OMAO"

android {
    namespace = "com.erotouch.omao"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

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
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        resValue("string", "app_name", appDisplayName)
    }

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
