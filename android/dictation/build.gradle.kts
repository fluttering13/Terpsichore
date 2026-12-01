plugins {
    id("com.android.asset-pack")
}

assetPack {
    packName.set("dictation")
    dynamicDelivery {
        deliveryType.set("install-time")
    }
}

// Stage the repository's pinned models into the asset-pack source directory.
// The generated destination is ignored by Git and recreated during each build.
val stageDictationModels by tasks.registering(Copy::class) {
    from(rootProject.file("../asset/models/dictation")) {
        into("asset/models/dictation")
    }
    from(rootProject.file("../asset/models/htdemucs_6s_fp16weights.onnx")) {
        into("asset/models")
    }
    into(layout.projectDirectory.dir("src/main/assets"))
}

tasks.matching { it.name == "preBuild" }.configureEach {
    dependsOn(stageDictationModels)
}
