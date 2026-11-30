plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.skyonet.sky_relink"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.skyonet.sky_relink"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    packaging.jniLibs.useLegacyPackaging = true
    packaging.jniLibs.keepDebugSymbols.addAll(listOf("**/libmihomo.so", "**/libsingbox.so", "**/libtunexec.so"))

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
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


// Avoid packaging a functioning UI with missing native engines on a clean checkout.
val verifyVpnEngines by tasks.registering {
    doLast {
        val abis = mapOf("android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a", "android-x64" to "x86_64")
        val platforms = providers.gradleProperty("target-platform").orNull?.split(",") ?: abis.keys
        for (abi in platforms.mapNotNull(abis::get)) {
            for (engine in listOf("mihomo", "singbox", "tunexec")) {
                check(file("src/main/jniLibs/$abi/lib$engine.so").isFile) {
                    "Missing Android engine $engine for $abi. Run tool/build_android_cores.py for mihomo and sing-box."
                }
            }
        }
    }
}
tasks.named("preBuild").configure { dependsOn(verifyVpnEngines) }
