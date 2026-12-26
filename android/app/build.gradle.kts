plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.bytarch.buckme_savings"
    compileSdk = flutter.compileSdkVersion
    // Pin to the NDK already preinstalled on the CI runner and used by
    // android/scripts/link_cactus.sh. Flutter's default (NDK 28.2) is not
    // preinstalled, so AGP downloads/unzips ~1 GB on every fresh runner.
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.bytarch.buckme_savings"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 30  // llama.cpp (llamadart) requires API 30+ (arm64-v8a)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.create("release") {
                storeFile = rootProject.file("keystore/buckme-release.jks")
                storePassword = "buckme123"
                keyAlias = "buckme-release"
                keyPassword = "buckme123"
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

dependencies {
    // NewPipeExtractor needs the NIO variant of desugaring below minSdk 33.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
    implementation("androidx.core:core:1.13.1")
    // YouTube extraction (signature deciphering, muxed/HLS streams).
    implementation("com.github.teamnewpipe:NewPipeExtractor:v0.27.2")
}

flutter {
    source = "../.."
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}
