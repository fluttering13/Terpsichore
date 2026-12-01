import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/music_practice/stem_separation.dart';

final class HtdemucsModelStore {
  const HtdemucsModelStore();

  static const assetPath = 'asset/models/htdemucs_6s_fp16weights.onnx';
  static const modelBytes = 136428532;
  static const _bundledAssets = MethodChannel('terpsichore/dictation_assets');
  static Future<String>? _pending;

  Future<String> obtain({
    required void Function(StemSeparationUpdate update) onProgress,
  }) async {
    onProgress(
      const StemSeparationUpdate(
        stage: StemSeparationStage.preparingModel,
        progress: 0,
      ),
    );
    final pending = _pending ??= _prepare();
    try {
      final path = await pending;
      onProgress(
        const StemSeparationUpdate(
          stage: StemSeparationStage.preparingModel,
          progress: 1,
        ),
      );
      return path;
    } finally {
      if (identical(_pending, pending)) _pending = null;
    }
  }

  // The hash-versioned cache prevents reuse of an older downloaded model.
  // The installed app only copies its bundled asset; no network is required.
  static Future<String> _prepare() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/models');
    await directory.create(recursive: true);
    final model = File('${directory.path}/htdemucs_6s_7ce55792.onnx');
    if (await model.exists() && await model.length() == modelBytes) {
      return model.path;
    }

    final temporary = File('${model.path}.preparing');
    if (await temporary.exists()) await temporary.delete();
    try {
      if (Platform.isAndroid) {
        await _bundledAssets.invokeMethod<void>('copy', {
          'asset': assetPath,
          'destination': temporary.path,
        });
      } else {
        final data = await rootBundle.load(assetPath);
        if (data.lengthInBytes != modelBytes) {
          throw const FormatException('Invalid bundled HTDemucs model');
        }
        await temporary.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      if (await temporary.length() != modelBytes) {
        throw const FormatException('Invalid bundled HTDemucs model');
      }
      if (await model.exists()) await model.delete();
      await temporary.rename(model.path);
      return model.path;
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
