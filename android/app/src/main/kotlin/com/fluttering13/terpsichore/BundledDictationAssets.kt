package com.fluttering13.terpsichore

import android.content.Context
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

internal object BundledDictationAssets {
    private val modelAsset = Regex("""asset/models/(dictation/(en|zh-en)/[\w.-]+\.onnx|dictation/(en|zh-en)/tokens\.txt|htdemucs_6s_fp16weights\.onnx)""")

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
                val cacheRoots = listOf("note_speech", "models").map {
                    File(context.filesDir, it).canonicalPath
                }
                require(modelAsset.matches(asset))
                require(cacheRoots.any { destination.path.startsWith("$it${File.separator}") })
                require(destination.name == "${asset.substringAfterLast('/')}.preparing")
                // Play install-time asset packs are exposed through the app's
                // AssetManager. Keep the Flutter asset lookup as debug fallback.
                val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
                val input = try {
                    context.assets.open(asset)
                } catch (_: Exception) {
                    context.assets.open(key)
                }
                input.use {
                    destination.outputStream().use { output -> it.copyTo(output) }
                }
                result.success(null)
            } catch (error: Exception) {
                result.error("DICTATION_ASSET", error.message, null)
            }
        }
    }
}
