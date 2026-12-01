import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/shared_video_playback/video_source.dart';
import 'package:terpsichore/infrastructure/saved_projects/dance_note_backup.dart';
import 'package:terpsichore/infrastructure/saved_projects/local_dance_note_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const backup = DanceNoteBackup();
  const store = LocalDanceNoteStore();
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('dance_note_backup_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    });
  });

  test(
    'ZIP restores notes, covers, ranges and shared video as editable copies',
    () async {
      expect(await backup.exportZip(), isNull);
      final original = File.fromUri(directory.uri.resolve('practice.mp4'));
      // Crosses a streaming chunk boundary.
      final media = List<int>.generate(1024 * 1024 + 3, (i) => i % 251);
      await original.writeAsBytes(media);
      final created = DateTime.utc(2026, 12, 1);
      final source = VideoSource(
        id: 'practice',
        path: original.path,
        label: 'Practice',
      );
      final cover = await File.fromUri(
        directory.uri.resolve('cover.jpg'),
      ).writeAsBytes([255, 216, 255, 217]);
      for (final id in ['first', 'second']) {
        await store.save(
          DanceNote(
            id: id,
            createdAt: created,
            title: '練習 $id',
            tags: ['轉身'],
            entries: const [DanceNoteEntry(body: '重心')],
            videos: [
              DanceNoteVideo(
                source: source,
                cover: await cover.readAsBytes(),
                entries: [
                  DanceNoteEntry(
                    body: '腳步',
                    segment: DanceNoteSegment(
                      start: const Duration(milliseconds: 1250),
                      end: const Duration(seconds: 3),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      }
      final zip = (await backup.exportZip())!;
      final before = await store.load();
      await File(before.first.videos.single.source.path).delete();
      await original.delete();

      final damaged = await zip.copy(
        File.fromUri(directory.uri.resolve('damaged.zip')).path,
      );
      final stream = InputFileStream(damaged.path);
      final contents = ZipDirectory()..read(stream);
      final videoHeader = contents.fileHeaders.singleWhere(
        (entry) => entry.filename.startsWith('media/'),
      );
      final videoStart =
          videoHeader.localHeaderOffset +
          30 +
          videoHeader.filename.length +
          (videoHeader.file!.extraField?.length ?? 0);
      stream.closeSync();
      final update = damaged.openSync(mode: FileMode.append);
      try {
        update.setPositionSync(videoStart);
        update.writeByteSync(255);
      } finally {
        update.closeSync();
      }
      await expectLater(backup.importZip(damaged.path), throwsFormatException);
      expect(await store.load(), hasLength(2));
      expect(
        await (await store.backupImportDirectory()).list().toList(),
        isEmpty,
      );

      expect(await backup.importZip(zip.path), 2);
      final all = await store.load();
      expect(all, hasLength(4));
      final restored = all
          .where((note) => note.id.startsWith('import_'))
          .toList();
      expect(
        restored.map((note) => note.title),
        unorderedEquals(['練習 first', '練習 second']),
      );
      final note = restored.first;
      final video = note.videos.single;
      expect(note.createdAt, created);
      expect(note.tags, ['轉身']);
      expect(note.entries.single.body, '重心');
      expect(video.cover, [255, 216, 255, 217]);
      expect(
        video.entries.single.segment!.start,
        const Duration(milliseconds: 1250),
      );
      expect(video.entries.single.segment!.end, const Duration(seconds: 3));
      expect(video.source.path, restored.last.videos.single.source.path);
      expect(await File(video.source.path).readAsBytes(), media);

      await store.save(
        DanceNote(
          id: note.id,
          createdAt: note.createdAt,
          title: '編輯後',
          tags: note.tags,
          entries: note.entries,
          videos: note.videos,
        ),
      );
      final edited = (await store.load()).singleWhere(
        (item) => item.id == note.id,
      );
      expect(edited.title, '編輯後');
      expect(edited.videos.single.source.path, video.source.path);
      await store.delete(edited);
      expect(await store.load(), hasLength(3));
      expect(
        await File(restored.last.videos.single.source.path).exists(),
        isTrue,
      );
    },
  );

  test('an invalid archive cannot install files or notes', () async {
    final zip = File.fromUri(directory.uri.resolve('invalid.zip'));
    final archive = Archive()..add(ArchiveFile.string('../outside.json', '{}'));
    await zip.writeAsBytes(ZipEncoder().encode(archive));
    await expectLater(backup.importZip(zip.path), throwsFormatException);
    expect(await store.load(), isEmpty);
    expect(
      await directory
          .list(recursive: true)
          .where((entry) => entry is File)
          .map((file) => file.uri.pathSegments.last)
          .toList(),
      ['invalid.zip'],
    );
  });
}
