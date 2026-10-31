import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/saved_projects/saved_project.dart';
import 'package:terpsichore/core/video_editing/edit_project.dart';
import 'package:terpsichore/infrastructure/video_editing/edit_media_service.dart';
import 'package:terpsichore/infrastructure/saved_projects/local_saved_project_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('editor_project_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });
  test(
    'named editor projects survive disk reload and remain independent from draft and other modes',
    () async {
      final file = File('${directory.path}/clip.mp4');
      await file.writeAsString('test media');
      final project = EditProject([
        EditClip(
          id: 'v',
          path: file.path,
          label: 'video',
          sourceDuration: 30,
          inPoint: 2,
          outPoint: 20,
          fadeIn: 1,
          volume: .4,
        ),
        EditClip(
          id: 'v2',
          path: file.path,
          label: 'second',
          sourceDuration: 30,
          outPoint: 15,
          start: 10,
          track: 2,
          isVideo: true,
        ),
        EditClip(
          id: 'a',
          path: file.path,
          label: 'music',
          sourceDuration: 30,
          outPoint: 25,
          start: -2,
          track: 1,
          volume: 0,
          unmutedVolume: .5,
        ),
      ]);
      final service = EditMediaService();
      final store = LocalSavedProjectStore.instance;
      final saved = await service.saveNamedProject(
        name: 'First',
        project: project,
        settings: {'format': 'mkv', 'fps': 60},
      );
      await store.save(
        name: 'Learning',
        mode: SavedProjectMode.learning,
        data: {},
      );
      await service.save(EditProject([]));
      final reopened = (await store.list(
        mode: SavedProjectMode.videoEditing,
      )).single;
      expect(reopened.id, saved.id);
      expect(reopened.data['fps'], 60);
      expect(
        EditProject.fromJson(
          Map<String, dynamic>.from(reopened.data['project'] as Map),
        ).toJson(),
        project.toJson(),
      );
      await service.saveNamedProject(
        id: saved.id,
        name: 'First',
        project: project.delete('a'),
        settings: {'format': 'mp4'},
      );
      expect((await store.list(mode: SavedProjectMode.videoEditing)).length, 1);
      await service.saveNamedProject(
        name: 'Copy',
        project: project,
        settings: {},
      );
      expect((await store.list(mode: SavedProjectMode.videoEditing)).length, 2);
      await store.rename(saved, 'Renamed');
      expect((await store.list()).any((p) => p.name == 'Renamed'), isTrue);
      await store.delete(saved.id);
      expect(await file.exists(), isTrue);
      expect((await store.list(mode: SavedProjectMode.learning)).length, 1);
      await file.delete();
      await expectLater(
        service.validateProjectMedia(project),
        throwsFormatException,
      );
    },
  );
}
