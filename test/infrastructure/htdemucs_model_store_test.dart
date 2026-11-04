import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/music_practice/stem_separation.dart';
import 'package:terpsichore/infrastructure/music_practice/htdemucs_model_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('bundled-music-test-');
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMessageHandler('flutter/assets', null);
    await dir.delete(recursive: true);
  });

  test(
    'incomplete bundled model fails without leaving a reusable cache',
    () async {
      messenger.setMockMessageHandler(
        'flutter/assets',
        (_) async => ByteData(16),
      );
      await expectLater(
        const HtdemucsModelStore().obtain(onProgress: (_) {}),
        throwsFormatException,
      );
      expect(await Directory('${dir.path}/models').list().toList(), isEmpty);
    },
  );

  test('prepared versioned cache is reused without reloading assets', () async {
    final model = File('${dir.path}/models/htdemucs_6s_7ce55792.onnx');
    await model.parent.create(recursive: true);
    final handle = await model.open(mode: FileMode.write);
    await handle.truncate(HtdemucsModelStore.modelBytes);
    await handle.close();
    var loads = 0;
    messenger.setMockMessageHandler('flutter/assets', (_) async {
      loads++;
      return ByteData(0);
    });
    final updates = <StemSeparationUpdate>[];
    final paths = await Future.wait(
      List.generate(
        2,
        (_) => const HtdemucsModelStore().obtain(onProgress: updates.add),
      ),
    );
    expect(paths, [model.path, model.path]);
    expect(loads, 0);
    expect(
      updates.every((u) => u.stage == StemSeparationStage.preparingModel),
      isTrue,
    );
    expect(updates.last.progress, 1);
  });
}
