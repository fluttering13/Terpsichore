import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/shared_video_playback/video_source.dart';
import 'package:terpsichore/entrypoints/mobile/screens/dance_notes_screen.dart';
import 'package:terpsichore/entrypoints/mobile/widgets/dictation_waveform.dart';
import 'package:terpsichore/infrastructure/engagement/emotion_backmail_service.dart';
import 'package:terpsichore/infrastructure/saved_projects/dance_note_dictation.dart';
import 'package:terpsichore/infrastructure/saved_projects/dictation_chinese_text.dart';
import 'package:terpsichore/infrastructure/saved_projects/local_dance_note_store.dart';
// The player plugin exposes its testing seam through its platform interface.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'video entries can be timed in the editor and play to their end',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('dance_note_range_'),
      ))!;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final originalPlatform = VideoPlayerPlatform.instance;
      final platform = _RangeVideoPlatform();
      VideoPlayerPlatform.instance = platform;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      addTearDown(() async {
        await tester.binding.setSurfaceSize(null);
        VideoPlayerPlatform.instance = originalPlatform;
        messenger.setMockMethodCallHandler(paths, null);
        await directory.delete(recursive: true);
      });
      const start = Duration(seconds: 2);
      const end = Duration(milliseconds: 3500);
      await tester.runAsync(() async {
        final media = await File('${directory.path}/video.mp4').create();
        await const LocalDanceNoteStore().save(
          DanceNote(
            id: 'range',
            createdAt: DateTime(2026),
            title: 'Practice range',
            tags: [],
            entries: [],
            videos: [
              DanceNoteVideo(
                source: VideoSource(
                  id: 'clip',
                  path: media.path,
                  label: 'Clip',
                ),
                entries: [
                  DanceNoteEntry(
                    body: '',
                    segment: DanceNoteSegment(start: start, end: end),
                  ),
                ],
              ),
            ],
          ),
        );
      });

      await tester.pumpWidget(const MaterialApp(home: DanceNotesScreen()));
      final note = find.text('Practice range');
      await _waitFor(tester, note);
      await tester.tap(note);
      await tester.pumpAndSettle();
      final range = find.text('00:02.000 – 00:03.500');
      await tester.ensureVisible(range);
      await tester.tap(range);
      await tester.pumpAndSettle();

      final player = platform.lastPlayer;
      expect(platform.positions[player], start);
      expect(platform.playing, {player});
      platform.positions[player] = const Duration(milliseconds: 3400);
      await tester.pump(const Duration(milliseconds: 100));
      expect(platform.playing, {player});
      platform.positions[player] = const Duration(milliseconds: 3600);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(platform.playing, isEmpty);
      expect(platform.positions[player], end);

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byIcon(Icons.play_arrow),
        ),
      );
      await tester.pump();
      expect(platform.playing, {player});
      expect(platform.positions[player], start);
      await tester.tap(find.text('關閉'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(platform.playing, isEmpty);

      await tester.tap(find.byTooltip('編輯筆記'));
      await tester.pumpAndSettle();
      await tester.tap(range);
      await tester.pumpAndSettle();
      final rangePicker = find.byType(RangeSlider);
      final editorPlayer = platform.lastPlayer;
      tester.widget<RangeSlider>(rangePicker).onChanged!(
        const RangeValues(2000, 5250),
      );
      await tester.pumpAndSettle();
      expect(
        platform.positions[editorPlayer],
        const Duration(milliseconds: 5250),
      );
      tester.widget<RangeSlider>(rangePicker).onChanged!(
        const RangeValues(4500, 5250),
      );
      await tester.pumpAndSettle();
      expect(
        platform.positions[editorPlayer],
        const Duration(milliseconds: 4500),
      );
      final playhead = find.byType(Slider);
      tester.widget<Slider>(playhead).onChanged!(5000);
      await tester.pumpAndSettle();
      expect(platform.positions[editorPlayer], const Duration(seconds: 5));
      await tester.tap(find.text('套用'));
      await tester.pumpAndSettle();
      expect(find.text('00:04.500 – 00:05.250'), findsOneWidget);

      await tester.tap(find.text('Clip').last);
      await tester.pumpAndSettle();
      tester.widget<RangeSlider>(rangePicker).onChanged!(
        const RangeValues(0, 1000),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('新增片段條目'));
      await tester.pumpAndSettle();
      expect(find.text('00:00.000 – 00:01.000'), findsOneWidget);
      await tester.tap(find.text('儲存'));
      await _waitFor(tester, find.byTooltip('編輯筆記'));
      final saved = (await tester.runAsync(const LocalDanceNoteStore().load))!;
      expect(
        saved.single.videos.single.entries.map((entry) => entry.segment!.end),
        [const Duration(milliseconds: 5250), const Duration(seconds: 1)],
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(platform.playing, isEmpty);
    },
  );

  test('dictation selects its model from the app language', () {
    expect(
      DanceNoteSpeechModel.forLanguage(AppLanguage.traditionalChinese),
      DanceNoteSpeechModel.chineseEnglish,
    );
    expect(
      DanceNoteSpeechModel.forLanguage(AppLanguage.english),
      DanceNoteSpeechModel.english,
    );
  });

  test(
    'Chinese dictation uses Taiwan characters and keeps mixed English',
    () async {
      const speech = '练习视频里的动作，记下脚步。Cross step 💃';
      expect(
        await formatDictationText(speech, AppLanguage.traditionalChinese),
        '練習影片裡的動作，記下腳步。Cross step 💃',
      );
      expect(await formatDictationText(speech, AppLanguage.english), speech);
    },
  );

  testWidgets('waveform paints microphone levels and stops sampling on close', (
    tester,
  ) async {
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AlertDialog(
          content: DictationWaveform(
            label: 'Live microphone waveform',
            readDecibels: () async {
              reads++;
              return 0;
            },
          ),
        ),
      ),
    );
    final painter = find.descendant(
      of: find.byType(DictationWaveform),
      matching: find.byType(CustomPaint),
    );
    final x = (tester.getSize(painter).width / 28) * 27.5;
    final peak = paints;
    for (var i = 0; i < 27; i++) {
      peak.line();
    }
    peak.line(p1: Offset(x, 2), p2: Offset(x, 46));
    expect(painter, isNot(peak));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(painter, peak);
    expect(reads, 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 160));
    expect(reads, 1);
  });

  testWidgets('new notes resume drafts, open preview and support deletion', (
    tester,
  ) async {
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('dance_notes_ui_'),
    );
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    const recorder = MethodChannel('com.llfbandit.record/messages');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => directory!.path);
    messenger.setMockMethodCallHandler(recorder, (call) async {
      if (call.method == 'hasPermission') return false;
      return null;
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(recorder, null);
      await directory!.delete(recursive: true);
    });

    Future<void> waitFor(Finder target) => _waitFor(tester, target);

    await tester.pumpWidget(const MaterialApp(home: DanceNotesScreen()));
    final empty = find.text('還沒有筆記');
    await waitFor(empty);
    await tester.tap(find.byType(FloatingActionButton));
    final title = find.byType(TextFormField);
    await waitFor(title);
    await tester.enterText(title, 'Practice draft');
    await tester.enterText(find.widgetWithText(TextField, '新增標籤'), 'House');
    await tester.tap(find.text('新增筆記條目'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, '條目標題'), 'Footwork');
    await tester.enterText(
      find.widgetWithText(TextField, '條目內容'),
      'Cross step',
    );
    final microphone = find.byTooltip('語音輸入');
    await tester.ensureVisible(microphone);
    await tester.tap(microphone);
    await tester.pumpAndSettle();
    expect(find.text('請允許麥克風權限，才能使用語音輸入。'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '關閉'));
    await tester.pumpAndSettle();
    expect(find.text('Cross step'), findsOneWidget);
    await tester.pageBack();
    await waitFor(empty);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await waitFor(title);
    expect(find.text('Practice draft'), findsOneWidget);
    expect(find.text('House'), findsOneWidget);
    expect(find.text('Footwork'), findsOneWidget);
    expect(find.text('Cross step'), findsOneWidget);
    final firstSaveMessage = find.text('不錯。看來你的雙腿終於開始理解本女神的教導了。');
    expect(firstSaveMessage, findsNothing);
    await tester.tap(find.widgetWithText(TextButton, '儲存'));
    final preview = find.byIcon(Icons.edit_outlined);
    await waitFor(preview);
    await tester.pumpAndSettle();
    expect(find.text('Practice draft'), findsOneWidget);
    expect(find.text('Footwork'), findsOneWidget);
    expect(find.text('Cross step'), findsOneWidget);
    expect(firstSaveMessage, findsOneWidget);
    final saved = (await tester.runAsync(
      const LocalDanceNoteStore().load,
    ))!.single;
    expect(
      await tester.runAsync(const LocalDanceNoteStore().loadDraft),
      isNull,
    );

    await tester.pageBack();
    await waitFor(find.widgetWithText(ListTile, 'Practice draft'));
    await tester.tap(find.widgetWithText(ListTile, 'Practice draft'));
    await waitFor(preview);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Practice draft'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '刪除'));
    await waitFor(empty);
    await tester.pumpAndSettle();
    expect(await tester.runAsync(const LocalDanceNoteStore().load), isEmpty);
    expect(
      await tester.runAsync(
        () => const LocalDanceNoteStore().claimFirstSaveMessage(saved),
      ),
      isFalse,
    );
  });

  testWidgets(
    'panes use a custom cover or the first frame of the first video',
    (tester) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('dance_notes_covers_'),
      ))!;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const ffmpeg = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
      const events = MethodChannel('flutter.arthenica.com/ffmpeg_kit_event');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final commands = <List<String>>[];
      final cover = File('asset/logo.png').readAsBytesSync();
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      messenger.setMockMethodCallHandler(events, (_) async => null);
      messenger.setMockMethodCallHandler(ffmpeg, (call) async {
        switch (call.method) {
          case 'ffmpegSession':
            final arguments = List<String>.from(
              call.arguments['arguments'] as List,
            );
            commands.add(arguments);
            File(arguments.last).writeAsBytesSync(cover);
            return {'sessionId': 1, 'command': arguments.join(' ')};
          case 'abstractSessionGetReturnCode':
            return 0;
          case 'getPlatform':
          case 'getArch':
          case 'getPackageName':
            return 'test';
          case 'isLTSBuild':
            return false;
          default:
            return null;
        }
      });
      addTearDown(() async {
        for (final channel in [paths, ffmpeg, events]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
        await directory.delete(recursive: true);
      });
      await tester.runAsync(() async {
        const store = LocalDanceNoteStore();
        for (final custom in [false, true]) {
          await store.save(
            DanceNote(
              id: custom ? 'custom' : 'automatic',
              createdAt: DateTime(2026),
              title: custom ? 'Custom cover' : 'Automatic cover',
              tags: [],
              entries: [],
              videos: [
                for (final name in ['first', 'second'])
                  DanceNoteVideo(
                    source: VideoSource(
                      id: '${custom}_$name',
                      path: (await File(
                        '${directory.path}/${custom}_$name.mp4',
                      ).writeAsString('video')).path,
                      label: name,
                    ),
                    cover: custom && name == 'second' ? cover : null,
                  ),
              ],
            ),
          );
        }
      });

      await tester.pumpWidget(const MaterialApp(home: DanceNotesScreen()));
      await _waitFor(tester, find.text('Automatic cover'));
      await tester.tap(find.byTooltip('切換至窗格'));
      await _waitFor(
        tester,
        find.descendant(
          of: find.widgetWithText(Card, 'Automatic cover'),
          matching: find.byType(Image),
        ),
      );
      expect(find.byType(Image), findsNWidgets(2));
      expect(commands, hasLength(1));
      final command = commands.single;
      expect(command[command.indexOf('-ss') + 1], '0.000000');
      expect(command[command.indexOf('-i') + 1], endsWith('false_first.mp4'));
    },
  );

  testWidgets('long press moves entries within and across video groups', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('dance_notes_reorder_'),
    ))!;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      messenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    });
    const store = LocalDanceNoteStore();
    await tester.runAsync(
      () => store.saveDraft(
        DanceNote(
          id: 'draft',
          createdAt: DateTime(2026),
          title: 'Reorder practice',
          tags: [],
          entries: [],
          videos: [
            DanceNoteVideo(
              source: VideoSource(
                id: 'one',
                path: '${directory.path}/one.mp4',
                label: 'one.mp4',
              ),
              entries: const [
                DanceNoteEntry(title: 'First', body: 'A'),
                DanceNoteEntry(title: 'Second', body: 'B'),
              ],
            ),
            DanceNoteVideo(
              source: VideoSource(
                id: 'two',
                path: '${directory.path}/two.mp4',
                label: 'two.mp4',
              ),
            ),
          ],
        ),
        '',
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: DanceNotesScreen()));
    await _waitFor(tester, find.text('還沒有筆記'));
    await tester.tap(find.byType(FloatingActionButton));
    await _waitFor(tester, find.text('Second'));
    await tester.pumpAndSettle();

    final video = find.text('one.mp4');
    final removeVideo = find.text('移除影片連結');
    expect(removeVideo, findsNothing);
    await tester.tap(video);
    await tester.pumpAndSettle();
    expect(removeVideo, findsOneWidget);
    await tester.tap(video);
    await tester.pumpAndSettle();
    expect(removeVideo, findsNothing);

    final handles = find.byIcon(Icons.drag_handle);
    Future<void> move(Finder handle, Offset target) async {
      final start = tester.getCenter(handle);
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 600));
      for (var step = 1; step <= 8; step++) {
        await gesture.moveTo(Offset.lerp(start, target, step / 8)!);
        await tester.pump(const Duration(milliseconds: 80));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await move(
      handles.at(1),
      tester.getCenter(handles.first) - const Offset(0, 16),
    );
    expect(
      tester.getTopLeft(find.text('Second')).dy,
      lessThan(tester.getTopLeft(find.text('First')).dy),
    );

    final viewport = tester.getRect(find.byType(ReorderableListView));
    await move(
      handles.last,
      Offset(tester.getCenter(handles.last).dx, viewport.bottom - 50),
    );
    expect(
      tester.getTopLeft(find.text('First')).dy,
      greaterThan(tester.getTopLeft(find.text('two.mp4')).dy),
    );
    final file = File('${directory.path}/dance_notes/new-note.draft');
    DanceNote? draft;
    for (var attempt = 0; attempt < 100; attempt++) {
      final json = await tester.runAsync(() async {
        try {
          return await file.readAsString();
        } on PathAccessException {
          // Windows can briefly lock the draft while it is being replaced.
          return null;
        }
      });
      if (json != null) {
        draft = DanceNote.fromJson(jsonDecode(json) as Map<String, dynamic>);
        if (draft.videos.length >= 2 &&
            draft.videos.first.entries.length == 1 &&
            draft.videos.first.entries.single.title == 'Second' &&
            draft.videos.last.entries.length == 1 &&
            draft.videos.last.entries.single.title == 'First') {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(draft!.videos.first.entries.single.title, 'Second');
    expect(draft.videos.last.entries.single.title, 'First');
  });

  test(
    'notes retain their local media, searchable tags and entries after edits',
    () async {
      final directory = await Directory.systemTemp.createTemp('dance_notes_');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await directory.delete(recursive: true);
      });

      final original = await File(
        '${directory.path}/practice.mp4',
      ).writeAsString('test media');
      final reference = await File(
        '${directory.path}/reference.mp4',
      ).writeAsString('reference media');
      const store = LocalDanceNoteStore();
      final createdAt = DateTime(2026, 12, 1, 19, 30);
      await Directory('${directory.path}/dance_notes').create();
      await File('${directory.path}/dance_notes/older-note.json').writeAsString(
        jsonEncode({
          'id': 'older-note',
          'createdAt': createdAt.toIso8601String(),
          'title': '排練',
          'tags': ['Hip Hop', '轉身'],
          'entries': [
            {'title': '重心', 'body': '重心放低'},
            '跟上節奏',
            '放鬆',
          ],
          'cover': base64Encode([255, 216, 255, 217]),
          'video': {
            'id': 'clip',
            'path': original.path,
            'label': 'practice.mp4',
          },
        }),
      );
      final note = (await store.load()).single;
      final video = note.videos.single;
      expect(note.createdAt.isAtSameMomentAs(createdAt), isTrue);
      expect(note.matches('2026/12/01 19:30 #轉身'), isTrue);
      expect(note.matches('2026-12-01'), isTrue);
      expect(note.matches('2026-12-02'), isFalse);
      expect(note.entries, isEmpty);
      expect(video.entries.map((entry) => entry.body), ['重心放低', '跟上節奏', '放鬆']);
      expect(video.entries.first.title, '重心');
      expect(note.matches('#轉身 節奏'), isTrue);
      expect(note.matches('HIP practice.mp4'), isTrue);
      expect(note.matches('跳躍'), isFalse);

      final newer = DateTime(2026, 12, 2, 20);
      final legacyId = newer.microsecondsSinceEpoch.toString();
      await File('${directory.path}/dance_notes/$legacyId.json').writeAsString(
        '{"id":"$legacyId","title":"舊格式筆記","tags":[],"entries":["舊條目"]}',
      );
      final edited = DanceNote(
        id: note.id,
        createdAt: note.createdAt,
        title: '下次排練',
        tags: note.tags,
        entries: [],
        videos: [
          DanceNoteVideo(
            source: video.source,
            cover: video.cover,
            entries: [video.entries[2], video.entries[0]],
          ),
          DanceNoteVideo(
            source: VideoSource(
              id: 'reference',
              path: reference.path,
              label: 'reference.mp4',
            ),
            entries: [video.entries[1]],
          ),
        ],
      );
      await store.save(edited);
      await original.delete();
      await reference.delete();
      final reloaded = await store.load();
      expect(reloaded.map((note) => note.id), [legacyId, note.id]);
      expect(reloaded.first.createdAt.isAtSameMomentAs(newer), isTrue);
      expect(reloaded.first.entries.single.title, isEmpty);
      expect(reloaded.first.entries.single.body, '舊條目');
      final updated = reloaded.last;
      expect(updated.createdAt.isAtSameMomentAs(createdAt), isTrue);
      expect(updated.title, '下次排練');
      expect(updated.videos.map((video) => video.source.label), [
        'practice.mp4',
        'reference.mp4',
      ]);
      expect(updated.videos.first.entries.map((entry) => entry.body), [
        '放鬆',
        '重心放低',
      ]);
      expect(updated.videos.last.entries.single.body, '跟上節奏');
      expect(updated.matches('reference.mp4 節奏'), isTrue);
      expect(updated.videos.first.cover, [255, 216, 255, 217]);
      expect(
        await File(updated.videos.first.source.path).readAsString(),
        'test media',
      );
      expect(
        await File(updated.videos.last.source.path).readAsString(),
        'reference media',
      );
    },
  );
}

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 350));
    if (target.evaluate().isNotEmpty) return;
  }
  expect(target, findsOneWidget);
}

final class _RangeVideoPlatform extends VideoPlayerPlatform {
  int lastPlayer = 0;
  final positions = <int, Duration>{};
  final playing = <int>{};

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final player = ++lastPlayer;
    positions[player] = Duration.zero;
    return player;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 10),
      size: const Size(320, 240),
    ),
  );

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> play(int playerId) async => playing.add(playerId);

  @override
  Future<void> pause(int playerId) async => playing.remove(playerId);

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => positions[playerId]!;

  @override
  Future<void> dispose(int playerId) async => playing.remove(playerId);
}
