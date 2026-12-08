plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.driver_monitoring"
    compileSdk = 37
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    // The bundled on-device AI model (assets/llm/*.gguf) is already
    // quantised; storing it uncompressed makes the first-run copy faster.
    androidResources {
        noCompress += "gguf"
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.driver_monitoring"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        externalNativeBuild {
            cmake {
                arguments += listOf("-DANDROID_STL=c++_static")
                cppFlags += listOf("-O3")
            }
        }
    }

    // On-device LLM (llama.cpp). See src/main/cpp/CMakeLists.txt.
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Bundle mesh detection so geometric eye/mouth calibration works offline.
    implementation("com.google.mlkit:face-mesh-detection:16.0.0-beta1")
    // Bundle head-pose angles so calibration remains on-device and offline.
    implementation("com.google.mlkit:face-detection:16.1.7")
    // Background monitoring camera (BackgroundCameraChannel.kt). Same CameraX
    // version the Flutter camera plugin already ships.
    implementation("androidx.camera:camera-camera2:1.6.2")
    implementation("androidx.camera:camera-lifecycle:1.6.2")
    // ListenableFuture for ProcessCameraProvider.getInstance(). It used to
    // arrive through LiteRT, removed with aggressive driving (19 Nov 2026).
    implementation("com.google.guava:guava:33.3.1-android")
}
