plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.empathos.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.empathos.app"
        // Android 7.0+, so an older tablet can still install it (the design doc's demo phone is Android 10+).
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    // Face check: the models are memory-mapped from the APK, so they must stay uncompressed.
    androidResources {
        noCompress += "tflite"
    }

    lint {
        // The release-only lint check crashes ("getProperty(...) must not be null"): its bundled
        // Kotlin 2.2 can't read the plugins' Kotlin 2.4 metadata. The app itself builds fine.
        checkReleaseBuilds = false
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Face check (Me > Face check): camera frames are read on the phone only, never sent anywhere.
dependencies {
    val camerax = "1.6.0" // the same as the camera plugin (journal photos)
    implementation("androidx.camera:camera-core:$camerax")
    implementation("androidx.camera:camera-camera2:$camerax")
    implementation("androidx.camera:camera-lifecycle:$camerax")
    implementation("androidx.camera:camera-view:$camerax")
    // Finds the face (BlazeFace short range, assets/face/).
    implementation("com.google.mediapipe:tasks-vision:0.10.26")
    // Runs our emotion model (assets/face/face_emotion.tflite). LiteRT is TensorFlow Lite's new name.
    implementation("com.google.ai.edge.litert:litert:1.4.0")
    // On the graphics chip when the phone supports it (much faster), else on the processor.
    implementation("com.google.ai.edge.litert:litert-gpu:1.4.0")
    implementation("com.google.ai.edge.litert:litert-gpu-api:1.4.0")
}
