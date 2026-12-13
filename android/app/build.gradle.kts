plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.whysignage.whysignage_player"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.whysignage.player"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        val ksPath = System.getenv("KEYSTORE_PATH")
        if (!ksPath.isNullOrBlank()) {
            create("release") {
                storeFile = file(ksPath)
                storePassword = System.getenv("KEYSTORE_PASSWORD") ?: ""
                keyAlias = System.getenv("KEY_ALIAS") ?: ""
                keyPassword = System.getenv("KEY_PASSWORD") ?: ""
            }
        }
    }

    sourceSets {
        getByName("main") {
            jniLibs.srcDirs("src/main/jniLibs")
        }
    }

    buildTypes {
        release {
            val relCfg = signingConfigs.findByName("release")
            signingConfig = if (System.getenv("WHYSIGNAGE_BUILD_UNSIGNED_APK") == "1") {
                null
            } else {
                relCfg ?: signingConfigs.getByName("debug")
            }
        }
    }
}

// Fail Android release builds if native PQC FFI shared library was not cross-compiled into jniLibs.
tasks.matching { it.name == "mergeReleaseJniLibFolders" }.configureEach {
    doFirst {
        val arm64Lib = file("src/main/jniLibs/arm64-v8a/libwhysignage_pqc_ffi.so")
        if (!arm64Lib.exists()) {
            throw GradleException(
                "Missing PQC native library at ${arm64Lib.absolutePath}. " +
                    "Run scripts/build_pqc_android.sh before building an Android release."
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Open-source (Apache-2.0) QR scanner that also works without Google Play Services.
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
}

flutter {
    source = "../.."
}
