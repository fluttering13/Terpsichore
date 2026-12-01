import com.android.build.api.dsl.LibraryExtension

plugins {
    id("com.android.application") apply false
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    if (name.startsWith("sherpa_onnx_android_")) {
        plugins.withId("com.android.library") {
            val original = "libonnxruntime.so"
            val isolated = "libsherpa-ort2.so"
            val nativeLibs = layout.projectDirectory.dir("src/main/jniLibs")
            val isolatedNativeLibs = layout.buildDirectory.dir("isolated-jni")
            val isolateSherpaRuntime = tasks.register<Sync>("isolateSherpaRuntime") {
                from(nativeLibs)
                into(isolatedNativeLibs)
                rename("^libonnxruntime\\.so$", isolated)
                doLast {
                    // Sherpa and the music plugin require different versioned ELF
                    // symbols. Rewrite Sherpa's SONAME and DT_NEEDED strings
                    // in place. Equal lengths preserve the ELF string offsets.
                    check(original.length == isolated.length)
                    val encoding = Charsets.ISO_8859_1
                    val originalName = "${original}\u0000"
                    val isolatedName = "${isolated}\u0000"
                    val libraries = destinationDir.walkTopDown().filter { it.extension == "so" }
                    var rewired = 0
                    for (library in libraries) {
                        val elf = library.readText(encoding)
                        if (originalName in elf) {
                            library.writeText(elf.replace(originalName, isolatedName), encoding)
                            rewired++
                        }
                    }
                    check(rewired >= 2) { "Could not isolate Sherpa-ONNX's native runtime" }
                }
            }
            extensions.configure<LibraryExtension> {
                sourceSets.named("main") {
                    jniLibs.setSrcDirs(listOf(isolatedNativeLibs))
                }
            }
            tasks.matching {
                it.name.startsWith("merge") && it.name.endsWith("JniLibFolders")
            }.configureEach {
                dependsOn(isolateSherpaRuntime)
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
    // tflite_flutter targets Java 11; AGP 9's built-in Kotlin otherwise inherits
    // the host JDK target (17/25), causing a Java/Kotlin target mismatch.
    if (name == "tflite_flutter") {
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
