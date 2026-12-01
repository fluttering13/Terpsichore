package com.fluttering13.terpsichore

import android.content.Context
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

internal object BundledDictationAssets {
    private val modelAsset = Regex("""asset/models/dictation/(en|zh-en)/([\w.-]+\.onnx|tokens\.txt)""")

    fun register(context: Context, messenger: BinaryMessenger) {
        MethodChannel(
            messenger,
            "terpsichore/dictation_assets",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            if (call.method != "copy") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val asset = requireNotNull(call.argument<String>("asset"))
                val destination = File(requireNotNull(call.argument<String>("destination"))).canonicalFile
                val cache = File(context.filesDir, "note_speech").canonicalPath
                require(modelAsset.matches(asset))
                require(destination.path.startsWith("$cache${File.separator}"))
                require(destination.name == "${asset.substringAfterLast('/')}.preparing")
                val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
                context.assets.open(key).use { input ->
                    destination.outputStream().use { output -> input.copyTo(output) }
                }
                result.success(null)
            } catch (error: Exception) {
                result.error("DICTATION_ASSET", error.message, null)
            }
        }
    }
}
