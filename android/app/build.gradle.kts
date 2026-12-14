plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.petcare.app"
    ndkVersion = flutter.ndkVersion
    // flutter_local_notifications 23.0.0 传递依赖 androidx.core:core:1.19.0，
    // 它要求 compileSdk >= 37；Flutter 工具默认给的是 36，会被 AGP 直接拦下。
    // 只抬 compileSdk，targetSdk / minSdk 仍跟随 Flutter 工具默认值。
    compileSdk = 37

    compileOptions {
        // flutter_local_notifications 的 Android 侧用到了 java.time / java.util.stream，
        // 在 minSdk 24 上必须开脱糖，否则运行时 NoClassDefFoundError。
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.petcare.app"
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

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // R8：AGP 9 默认对 release 全量跑 R8（实测 minifyReleaseWithR8 36.7s）。
            // 本项目 release 用 debug 签名、只做内测分发，先关掉压缩换构建速度；
            // 要上架时改回 true 并补 proguard-rules.pro。
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    lint {
        // lintVital 是 AGP 对 release 变体强制跑的「致命 lint」，
        // 每个 Flutter 插件工程也会各跑一遍（实测 10 个任务合计约 152s）。
        // 日常打包关掉；发版前用 ./gradlew lintVitalRelease 单独跑一次。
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

dependencies {
    // 与 flutter_local_notifications 插件内圈定的版本保持一致，避免脱糖库重复/冲突。
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
