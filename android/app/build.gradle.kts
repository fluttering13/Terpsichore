import java.util.Properties
import java.security.MessageDigest

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val uploadKeyProperties = Properties()
val uploadKeyFile = rootProject.file("key.properties")
if (uploadKeyFile.exists()) {
    uploadKeyFile.inputStream().use { uploadKeyProperties.load(it) }
}

android {
    namespace = "com.fluttering13.terpsichore"
    assetPacks += listOf(":dictation")
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.fluttering13.terpsichore"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // ARM32 and both 64-bit targets have complete engines and runtimes.
        // Exclude x86: dependencies contain it, but Flutter has no release engine.
        ndk.abiFilters.addAll(listOf("armeabi-v7a", "arm64-v8a", "x86_64"))
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["emotionLauncherAlias"] = "FlutterLauncherIcon"
    }

    signingConfigs {
        create("release") {
            keyAlias = uploadKeyProperties.getProperty("keyAlias")
            keyPassword = uploadKeyProperties.getProperty("keyPassword")
            storeFile = uploadKeyProperties.getProperty("storeFile")?.let { rootProject.file(it) }
            storePassword = uploadKeyProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        debug {
            // Keep this component name stable so launcher caches cannot retain
            // a new Terpsichore shortcut after every debug installation.
            manifestPlaceholders["emotionLauncherAlias"] = "FlutterDebugLauncher"
        }
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }

    packaging {
        jniLibs.useLegacyPackaging = true
        // These .so-named files are runtime archives, not ELF libraries.
        jniLibs.keepDebugSymbols += setOf("**/libpython.zip.so", "**/libffmpeg.zip.so")
    }

    androidResources {
        noCompress += listOf("onnx")
        // Local Python regression checks must not add bytecode to the APK.
        ignoreAssetsPattern = "!.svn:!.git:!.ds_store:!*.scc:.*:!CVS:!thumbs.db:!picasa.ini:!*~:__pycache__:*.pyc"
    }
}

// Keep Sherpa models out of the Play base module. The install-time asset pack
// makes them available offline immediately after Play installs the app.
tasks.matching { it.name == "copyFlutterAssetsRelease" }.configureEach {
    doLast {
        outputs.files.files.forEach { output ->
            val modelAssets = output.resolve("flutter_assets/asset/models/dictation")
            if (modelAssets.exists()) modelAssets.deleteRecursively()
            output.resolve("flutter_assets/asset/models/htdemucs_6s_fp16weights.onnx").delete()
        }
    }
}
tasks.matching { it.name == "assetPackReleasePreBundleTask" }.configureEach {
    dependsOn(":dictation:stageDictationModels")
}

tasks.matching { it.name == "validateSigningRelease" }.configureEach {
    doFirst {
        check(uploadKeyFile.exists()) {
            "Release signing requires android/key.properties and an upload keystore. See docs/internal-testing.md."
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

// Building must never mutate an installed app's launcher state. When a dynamic
// alias is active, launch MainActivity explicitly instead of resetting icons.

val verifyBundledInferenceModels by tasks.registering {
    val models = mapOf(
        "asset/models/htdemucs_6s_fp16weights.onnx" to "7ce55792e2231c93fbf92de95f5fd5b3a5e6c89f7db690dfd693e8f1dce56869",
        "asset/models/movenet-thunder-int8.tflite" to "b72fed22707cd6fb94b5a248b9bddb9c062b9f445471b4fa263407cf6d222011",
        "android/app/src/main/assets/pose3d/nlf-l-int8.onnx" to "f4a308e6e5b6c61a13cd543e3651921de3d92785a4db1053f87953e3904db975",
    )
    inputs.files(models.keys.map { rootProject.file("../$it") })
    doLast {
        for ((path, expected) in models) {
            val model = rootProject.file("../$path")
            check(model.isFile) { "Missing bundled model $path. Restore model assets before building." }
            val digest = MessageDigest.getInstance("SHA-256")
            model.inputStream().use { input ->
                val buffer = ByteArray(1024 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            val actual = digest.digest().joinToString("") { "%02x".format(it) }
            check(actual == expected) { "Bundled model checksum mismatch: $path. Run git lfs pull or restore the pinned model." }
        }
    }
}
tasks.matching { it.name == "preBuild" }.configureEach { dependsOn(verifyBundledInferenceModels) }

// AI alignment must work from bundled assets, including on the first offline
// launch. Fail the build if dependency or asset-filter changes remove a model.
tasks.matching { it.name in setOf("mergeDebugAssets", "mergeProfileAssets", "mergeReleaseAssets") }
    .configureEach {
        doLast {
            for (asset in listOf(
                "pose_person_detector_f16.tflite",
                "pose_landmark_detector_full_f16_inf.tflite",
                "pose_tracking_graph.binarypb",
                "pose_non_tracking_graph.binarypb",
            )) {
                val bundled = outputs.files.asFileTree.matching {
                    include("**/mlkit_pose/$asset")
                }.files
                check(bundled.any { it.isFile && it.length() > 0 }) {
                    "AI alignment requires bundled mlkit_pose/$asset; check pose-detection-accurate and asset filters."
                }
            }
            val nlfModels = outputs.files.asFileTree.matching {
                include("**/pose3d/nlf-l-int8.onnx")
            }.files
            check(nlfModels.any { it.isFile && it.length() == 126298385L }) {
                "3D Pose requires the complete bundled pose3d/nlf-l-int8.onnx model (126298385 bytes)."
            }
        }
    }

dependencies {
    implementation("com.antonkarpenko:ffmpeg-kit-min-gpl:2.2.2")
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
    implementation("io.github.junkfood02.youtubedl-android:ffmpeg:0.18.1")
    // Android pose uses Accurate; ONNX remains required by music stem separation.
    implementation("com.google.mlkit:pose-detection-accurate:18.0.0-beta5")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.23.0")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("junit:junit:4.13.2")
}
