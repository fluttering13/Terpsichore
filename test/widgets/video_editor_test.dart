import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/video_conversion/video_conversion.dart';
import 'package:terpsichore/core/video_editing/edit_project.dart';
import 'package:terpsichore/entrypoints/mobile/screens/video_editor_screen.dart';
import 'package:terpsichore/infrastructure/video_editing/edit_media_service.dart';
import 'package:terpsichore/infrastructure/video_editing/edit_live_preview.dart';
import 'package:video_player/video_player.dart';
import 'package:terpsichore/core/saved_projects/saved_project.dart';
import 'package:terpsichore/entrypoints/mobile/widgets/saved_project_controls.dart';

class _TrimSource implements EditPreviewSource {
  int seeks = 0;
  @override
  VideoPlayerController? get video => null;
  @override
  double position = 0;
  @override
  bool get buffering => false;
  @override
  bool get completed => false;
  @override
  Object? get error => null;
  @override
  Future<double> readPosition() async => position;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> seek(double seconds) async {
    seeks++;
    position = seconds;
  }

  @override
  Future<void> volume(double value) async {}
  @override
  void play() {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> dispose() async {}
}

class _Media extends EditMediaService {
  final named = <String, SavedProject>{};
  bool missingMedia = false;
  @override
  Future<void> validateProjectMedia(EditProject project) async {
    if (missingMedia) throw const FormatException('Missing media');
  }

  @override
  Future<SavedProject> saveNamedProject({
    String? id,
    required String name,
    required EditProject project,
    required Map<String, Object?> settings,
  }) async {
    final saved = SavedProject(
      id: id ?? 'saved-${named.length}',
      name: name,
      mode: SavedProjectMode.videoEditing,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      data: {'project': project.toJson(), ...settings},
    );
    named[saved.id] = saved;
    return saved;
  }

  EditClip? pickedClip;
  EditImportSource? pickedFrom;
  bool? pickedAsVideo;
  @override
  Future<EditClip?> pick({
    required bool video,
    required int track,
    EditImportSource source = EditImportSource.files,
  }) async {
    pickedFrom = source;
    pickedAsVideo = video;
    return pickedClip?.copyWith(track: track, isVideo: video);
  }

  EditProject draft = EditProject([
    const EditClip(
      id: 'one',
      path: 'test.mp4',
      label: 'Dance clip',
      sourceDuration: 20,
      outPoint: 10,
    ),
  ]);
  @override
  Future<EditProject?> load() async => draft;
  @override
  Future<void> save(EditProject project) async {
    draft = project;
  }
}

void main() {
  for (final tinyGap in [false, true]) {
    testWidgets(
      'visible gap controls remove gaps including tiny gaps (tiny=$tinyGap)',
      (tester) async {
        final media = _Media();
        media.draft = EditProject([
          media.draft.clips.single.copyWith(start: tinyGap ? .01 : 3),
          const EditClip(
            id: 'audio',
            path: 'a',
            label: 'Music',
            sourceDuration: 20,
            outPoint: 20,
            start: -1,
            track: 1,
          ),
        ]);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: VideoEditorScreen(mediaService: media)),
          ),
        );
        await tester.pumpAndSettle();
        if (tinyGap) {
          final button = find.byKey(const ValueKey('remove-gap-list'));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(find.text('Choose a gap to remove'), findsOneWidget);
          await tester.tap(find.text('Video track 1').last);
        } else {
          final marker = find.byKey(const ValueKey('gap-0-0.0'));
          await tester.ensureVisible(marker);
          await tester.pumpAndSettle();
          await tester.tap(marker);
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove gap'));
        await tester.pumpAndSettle();
        expect(media.draft.clips.first.start, 0);
        expect(media.draft.clips.last.start, -1);
        expect(find.byKey(const ValueKey('remove-gap-list')), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'portrait editing keeps preview and transport fixed while scrolling tracks',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final media = _Media();
      media.draft = EditProject([
        for (var i = 0; i < 6; i++)
          EditClip(
            id: 'v$i',
            path: 'v$i',
            label: 'Video $i',
            sourceDuration: 20,
            outPoint: 10,
            track: i,
            isVideo: true,
          ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      final preview = find.byKey(const ValueKey('editor-preview-viewport'));
      final play = find.byTooltip('Play / pause');
      final before = tester.getRect(preview), playBefore = tester.getRect(play);
      expect(
        find.byType(DropdownButtonFormField<VideoOutputFormat>),
        findsNothing,
      );
      await tester.drag(
        find.byKey(const ValueKey('editor-workspace-scroll')),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(preview), before);
      expect(tester.getRect(play), playBefore);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'editor saves named projects, opens full settings and keeps new drafts separate',
    (tester) async {
      final media = _Media();
      final live = EditLivePreview(sourceFactory: (_) => _TrimSource());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoEditorScreen(mediaService: media, livePreview: live),
          ),
        ),
      );
      await tester.pumpAndSettle();
      SavedProjectControls controls() => tester.widget<SavedProjectControls>(
        find.byType(SavedProjectControls),
      );
      expect(controls().mode, SavedProjectMode.videoEditing);
      controls().onSave();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Dance project');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(media.named.length, 1);
      final saved = media.named.values.single;
      expect(saved.name, 'Dance project');
      expect(saved.data['format'], 'mp4');
      controls().onSave();
      await tester.pumpAndSettle();
      expect(media.named.length, 1);
      final restored = SavedProject(
        id: saved.id,
        name: saved.name,
        mode: saved.mode,
        createdAt: saved.createdAt,
        updatedAt: saved.updatedAt,
        data: {...saved.data, 'format': 'mkv', 'quality': 'high', 'fps': 60},
      );
      await tester.tap(find.byTooltip('Project options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New draft'));
      await tester.pumpAndSettle();
      expect(media.draft.clips, isEmpty);
      expect(controls().canSave, isFalse);
      controls().onLoad(restored);
      await tester.pumpAndSettle();
      expect(media.draft.clips.single.id, 'one');
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
            .onPressed,
        isNull,
      );
      controls().onSave();
      await tester.pumpAndSettle();
      expect(media.named.values.single.data['format'], 'mkv');
      expect(media.named.values.single.data['fps'], 60);
      await tester.tap(find.byTooltip('Project options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save as new project'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Second project');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(media.named.length, 2);
      media.missingMedia = true;
      controls().onLoad(restored);
      await tester.pumpAndSettle();
      expect(find.textContaining('Project：Second project'), findsOneWidget);
      expect(find.textContaining('Missing media'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('new audio starts at zero even when playhead is elsewhere', (
    tester,
  ) async {
    final media = _Media();
    media.pickedClip = const EditClip(
      id: 'music',
      path: 'music',
      label: 'Music',
      sourceDuration: 20,
      outPoint: 20,
    );
    final live = EditLivePreview(sourceFactory: (_) => _TrimSource());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoEditorScreen(mediaService: media, livePreview: live),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await live.seek(5);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add audio'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from files'));
    await tester.pumpAndSettle();
    expect(media.draft.clips.last.start, 0);
    expect(media.draft.clips.last.isVideo, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
  for (final ruler in [false, true]) {
    testWidgets('timeline drag previews frames before release (ruler=$ruler)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final media = _Media();
      final source = _TrimSource();
      final live = EditLivePreview(sourceFactory: (_) => source);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoEditorScreen(mediaService: media, livePreview: live),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final control = find.byKey(
        ValueKey(ruler ? 'timeline-ruler-scrub' : 'playback-position'),
      );
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      final rect = tester.getRect(control);
      final gesture = await tester.startGesture(
        Offset(rect.left + rect.width * .2, rect.center.dy),
      );
      await gesture.moveBy(Offset(rect.width * .2, 0));
      await tester.pumpAndSettle();
      expect(source.seeks, greaterThan(0));
      final first = source.position;
      expect(first, greaterThan(2));
      await gesture.moveBy(Offset(rect.width * .2, 0));
      await tester.pumpAndSettle();
      expect(source.position, greaterThan(first + 1));
      expect(live.currentVideo?.id, 'one');
      expect(live.playing, isFalse);
      expect(media.draft.clips.single.start, 0);
      expect(media.draft.clips.single.outPoint, 10);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('moving a video previews its new source time at the playhead', (
    tester,
  ) async {
    final media = _Media();
    final source = _TrimSource();
    final live = EditLivePreview(sourceFactory: (_) => source);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoEditorScreen(mediaService: media, livePreview: live),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await live.seek(5);
    await tester.pumpAndSettle();
    final clip = find.byKey(const ValueKey('clip-0-one'));
    await tester.ensureVisible(clip);
    await tester.pumpAndSettle();
    final width = tester.getSize(clip).width;
    final gesture = await tester.startGesture(tester.getCenter(clip));
    await gesture.moveBy(Offset(width * .2, 0));
    await tester.pumpAndSettle();
    expect(source.position, closeTo(3, .05));
    expect(live.position, 5);
    expect(media.draft.clips.single.start, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(media.draft.clips.single.start, closeTo(2, .05));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'video right handle scrubs its last frame inside a longer composition',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final media = _Media();
      media.draft = media.draft.add(
        const EditClip(
          id: 'lower',
          path: 'lower',
          label: 'Lower video',
          sourceDuration: 20,
          outPoint: 20,
          track: 1,
          isVideo: true,
        ),
      );
      final sources = <String, _TrimSource>{};
      final live = EditLivePreview(
        sourceFactory: (c) => sources[c.id] = _TrimSource(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoEditorScreen(mediaService: media, livePreview: live),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final right = find.byKey(const ValueKey('trim-0-one-right'));
      await tester.ensureVisible(right);
      await tester.pumpAndSettle();
      final width = tester
          .getSize(find.byKey(const ValueKey('clip-0-one')))
          .width;
      final preview = find.byKey(const ValueKey('editor-preview-viewport'));
      final timeline = find.byKey(const ValueKey('timeline-viewport'));
      final previewRect = tester.getRect(preview);
      final timelineRect = tester.getRect(timeline);
      final gesture = await tester.startGesture(tester.getCenter(right));
      await gesture.moveBy(Offset(-width * .2, 0));
      await tester.pumpAndSettle();
      expect(tester.getRect(preview), previewRect);
      expect(tester.getRect(timeline), timelineRect);
      for (final delta in [width * .1, -width * .1]) {
        await gesture.moveBy(Offset(delta, 0));
        await tester.pumpAndSettle();
        expect(tester.getRect(preview), previewRect);
        expect(tester.getRect(timeline), timelineRect);
      }
      final seeksBeforeBurst = sources['one']!.seeks;
      await gesture.moveBy(Offset(width * .02, 0));
      await tester.pump(const Duration(milliseconds: 4));
      await gesture.moveBy(Offset(-width * .02, 0));
      await tester.pump(const Duration(milliseconds: 4));
      expect(sources['one']!.seeks, seeksBeforeBurst);
      await tester.pump(const Duration(milliseconds: 60));
      expect(sources['one']!.seeks, seeksBeforeBurst + 1);
      expect(live.position, closeTo(8, .05));
      expect(live.currentVideo?.id, 'one');
      expect(sources['one']!.position, closeTo(7.999, .05));
      expect(live.playing, isFalse);
      final transport = tester.widget<Slider>(
        find.byKey(const ValueKey('playback-position')),
      );
      expect(transport.value, closeTo(8, .05));
      expect(transport.max, 20);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(media.draft.clips.first.end, closeTo(8, .05));
      expect(media.draft.videoDuration, 20);
      expect(live.rangeEnd, 20);
      expect(live.currentVideo?.id, 'one');
      expect(live.position, closeTo(8, .05));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'adding video creates a separate track and long press changes priority',
    (tester) async {
      final media = _Media();
      media.pickedClip = const EditClip(
        id: 'two',
        path: 'two',
        label: 'Second video',
        sourceDuration: 15,
        outPoint: 15,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add video'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from files'));
      await tester.pumpAndSettle();
      expect(media.draft.tracks(video: true), [0, 1]);
      expect(media.draft.clips.last.start, 10);
      expect(media.draft.videoDuration, 25);
      expect(media.draft.videoAt(5)?.id, 'one');
      final tile = find.byKey(const ValueKey('clip-1-two'));
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.longPress(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move track up'));
      await tester.pumpAndSettle();
      expect(media.draft.videoAt(12)?.id, 'two');
      expect(find.byKey(const ValueKey('clip-0-two')), findsOneWidget);
      expect(find.byKey(const ValueKey('clip--1-two')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('long press blank area removes only that track gap', (
    tester,
  ) async {
    final media = _Media();
    media.draft = EditProject([
      media.draft.clips.single.copyWith(start: 4, outPoint: 6),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VideoEditorScreen(mediaService: media)),
      ),
    );
    await tester.pumpAndSettle();
    final viewport = find.byKey(const ValueKey('timeline-viewport'));
    await tester.ensureVisible(viewport);
    await tester.pumpAndSettle();
    final rect = tester.getRect(viewport);
    await tester.longPressAt(
      Offset(rect.left + rect.width * .2, rect.top + 55),
    );
    await tester.pumpAndSettle();
    expect(find.text('Remove gap'), findsOneWidget);
    await tester.tap(find.text('Remove gap'));
    await tester.pumpAndSettle();
    expect(media.draft.clips.single.start, 0);
    expect(media.draft.clips.single.duration, 6);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'audio can be dragged before video zero without trimming its source',
    (tester) async {
      final media = _Media();
      media.draft = media.draft.add(
        const EditClip(
          id: 'audio',
          path: 'a',
          label: 'Soundtrack',
          sourceDuration: 20,
          outPoint: 20,
          track: 1,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('clip-1-audio'));
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      final width = tester.getSize(tile).width;
      await tester.drag(tile, Offset(-width / 4, 0));
      await tester.pumpAndSettle();
      final moved = media.draft.clips.firstWhere((c) => c.id == 'audio');
      expect(moved.start, closeTo(-5, .1));
      expect(moved.inPoint, 0);
      expect(moved.outPoint, 20);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final originalAudio in [true, false]) {
    testWidgets('long press audio toggles mute (original=$originalAudio)', (
      tester,
    ) async {
      final media = _Media();
      media.draft = EditProject([
        media.draft.clips.single.copyWith(
          track: originalAudio ? 0 : 1,
          isVideo: originalAudio,
          volume: .4,
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.byKey(ValueKey('clip-${originalAudio ? -1 : 1}-one'));
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.longPress(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mute'));
      await tester.pumpAndSettle();
      expect(media.draft.clips.single.volume, 0);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.longPress(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unmute'));
      await tester.pumpAndSettle();
      expect(media.draft.clips.single.volume, .4);
      expect(media.draft.clips.single.start, 0);
      expect(media.draft.clips.single.duration, 10);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'add audio offers gallery and files; gallery retains audio-only intent',
    (tester) async {
      final media = _Media();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add audio'));
      await tester.pumpAndSettle();
      expect(find.text('Choose video from gallery'), findsOneWidget);
      expect(find.text('Choose from files'), findsOneWidget);
      expect(find.text('Import only the audio track'), findsOneWidget);
      await tester.tap(find.text('Choose video from gallery'));
      await tester.pumpAndSettle();
      expect(media.pickedFrom, EditImportSource.gallery);
      expect(media.pickedAsVideo, isFalse);
      expect(media.draft.clips.length, 1);
      await tester.tap(find.text('Add video'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from files'));
      await tester.pumpAndSettle();
      expect(media.pickedFrom, EditImportSource.files);
      expect(media.pickedAsVideo, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'clip edge handles trim in place, no separate slider or default effects row',
    (tester) async {
      final media = _Media();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Effects: fades'), findsNothing);
      final play = find.byTooltip('Play / pause');
      expect(
        tester.getTopLeft(play).dx,
        lessThan(tester.getTopLeft(find.text('Add video')).dx),
      );
      final tile = find.textContaining('Dance clip').first;
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      expect(find.byType(RangeSlider), findsNothing);
      final right = find.byKey(const ValueKey('trim-0-one-right'));
      final left = find.byKey(const ValueKey('trim-0-one-left'));
      expect(right, findsOneWidget);
      expect(left, findsOneWidget);
      final fullWidth = tester
          .getSize(find.byKey(const ValueKey('clip-0-one')))
          .width;
      final viewport = tester.getRect(
        find.byKey(const ValueKey('timeline-viewport')),
      );
      expect(tester.getRect(right).right, lessThanOrEqualTo(viewport.right));
      expect(tester.getRect(left).left, greaterThanOrEqualTo(viewport.left));
      await tester.drag(right, Offset(-fullWidth * .2, 0));
      await tester.pumpAndSettle();
      expect(media.draft.clips.single.outPoint, closeTo(8, .05));
      await tester.drag(left, Offset(fullWidth * .2, 0));
      await tester.pumpAndSettle();
      expect(media.draft.clips.single.inPoint, closeTo(2, .05));
      expect(media.draft.clips.single.start, closeTo(2, .05));
      expect(media.draft.clips.single.end, closeTo(8, .05));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'zoom starts with entire project visible and only zooms in to the right',
    (tester) async {
      final media = _Media();
      media.draft = EditProject([
        media.draft.clips.single.copyWith(outPoint: 20),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('timeline-viewport')),
      );
      final zoom = find.byKey(const ValueKey('timeline-zoom'));
      await tester.scrollUntilVisible(
        zoom,
        80,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<Slider>(zoom).value, 1);
      final before = tester
          .getSize(find.byKey(const ValueKey('clip-0-one')))
          .width;
      final viewport = tester
          .getSize(find.byKey(const ValueKey('timeline-viewport')))
          .width;
      expect(before, closeTo(viewport, .01));
      tester.widget<Slider>(zoom).onChanged!(2);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('clip-0-one'))).width,
        closeTo(before * 2, .01),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('effects row appears only for a clip with a fade', (
    tester,
  ) async {
    final media = _Media();
    media.draft = media.draft.update(
      media.draft.clips.single.copyWith(fadeIn: 1),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VideoEditorScreen(mediaService: media)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Effects: fades'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Effects: fades'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'long press delete leaves undo available and autosaves restored draft',
    (tester) async {
      final media = _Media();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoEditorScreen(mediaService: media)),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.textContaining('Dance clip').first;
      await tester.ensureVisible(tile);
      await tester.longPress(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete (keep gap)'));
      await tester.pumpAndSettle();
      expect(media.draft.clips, isEmpty);
      await tester.scrollUntilVisible(
        find.byTooltip('Undo'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(media.draft.clips.single.id, 'one');
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final width in [320.0, 390.0, 850.0]) {
    testWidgets('editor and export controls fit width $width', (tester) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 850),
              textScaler: TextScaler.linear(1.3),
            ),
            child: Scaffold(body: VideoEditorScreen(mediaService: _Media())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final format = find.byType(DropdownButtonFormField<VideoOutputFormat>);
      expect(format, findsNothing);
      await tester.tap(find.byTooltip('Export settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(format);
      await tester.pumpAndSettle();
      await tester.tap(format);
      await tester.pumpAndSettle();
      await tester.tap(find.text('AVI').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButtonFormField<VideoCodec>>(
              find.byType(DropdownButtonFormField<VideoCodec>),
            )
            .initialValue,
        VideoCodec.mpeg4,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
