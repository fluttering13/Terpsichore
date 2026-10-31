import 'dart:async';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_android/video_player_android.dart';
// Generated bridge is used here to verify the actual Android command route.
// ignore: implementation_imports
import 'package:video_player_android/src/messages.g.dart';
import 'package:terpsichore/core/video_editing/edit_project.dart';
import 'package:terpsichore/infrastructure/video_editing/edit_live_preview.dart';

class _RecordingAndroidApi extends VideoPlayerInstanceApi {
  final calls = <String>[];
  @override
  Future<void> seekTo(int position) async => calls.add('seek:$position');
  @override
  Future<void> scrubTo(int position) async => calls.add('scrub:$position');
}

class _AndroidSource extends _Source {
  _AndroidSource(this.platform);
  final AndroidVideoPlayer platform;
  @override
  Future<void> seek(double seconds) async {
    await platform.seekTo(1, Duration(milliseconds: (seconds * 1000).round()));
    await super.seek(seconds);
  }
}

class _Source implements EditPreviewSource {
  @override
  VideoPlayerController? get video => null;
  @override
  double position = 0;
  final clock = Stopwatch();
  int seeks = 0, volumeChanges = 0;
  @override
  bool buffering = false;
  double nativeEnd = double.infinity;
  @override
  bool get completed =>
      position + clock.elapsedMicroseconds / 1000000 >= nativeEnd;
  @override
  Future<double> readPosition() async => math.min(
    nativeEnd,
    position + (buffering ? 0 : clock.elapsedMicroseconds / 1000000),
  );
  @override
  Object? error;
  double gain = 0;
  bool playing = false, disposed = false;
  Completer<void>? ready;
  Completer<void>? seekReady;
  @override
  Future<void> initialize() async {
    await ready?.future;
  }

  @override
  Future<void> seek(double seconds) async {
    await seekReady?.future;
    seeks++;
    clock.reset();
    position = seconds;
  }

  @override
  Future<void> volume(double value) async {
    volumeChanges++;
    gain = value;
  }

  @override
  void play() {
    playing = true;
    clock.start();
  }

  @override
  Future<void> pause() async {
    position = await readPosition();
    clock.stop();
    clock.reset();
    playing = false;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'editor drag uses Android scrubTo; release and playback use normal seekTo',
    () async {
      final api = _RecordingAndroidApi();
      final platform = AndroidVideoPlayer(playerApiProvider: (_) => api);
      platform.ensurePlayerInitialized(
        1,
        const VideoPlayerTextureViewState(textureId: 1),
      );
      final source = _AndroidSource(platform);
      final live = EditLivePreview(sourceFactory: (_) => source);
      const video = EditClip(
        id: 'v',
        path: 'v',
        label: 'v',
        sourceDuration: 20,
        outPoint: 10,
      );
      final project = EditProject([video]);
      live.setProject(project);
      await live.seek(1);
      await live.previewTimeline(project, 2);
      await live.previewTimeline(project, 3);
      await live.seek(3);
      await live.previewTrimEnd(EditProject([video.copyWith(outPoint: 8)]), 8);
      await live.seek(8, beforeBoundary: true);
      expect(api.calls, [
        'seek:1000',
        'scrub:2000',
        'scrub:3000',
        'seek:3000',
        'scrub:7999',
        'seek:7999',
      ]);
      api.calls.clear();
      await live.play();
      expect(api.calls, ['seek:0']);
      await live.pause();
      live.dispose();
    },
  );
  test(
    'drag previews skip audio seeks and release resynchronizes audio',
    () async {
      final sources = <String, _Source>{};
      final live = EditLivePreview(
        sourceFactory: (c) => sources[c.id] = _Source(),
      );
      const video = EditClip(
        id: 'v',
        path: 'v',
        label: 'v',
        sourceDuration: 20,
        outPoint: 10,
      );
      const audio = EditClip(
        id: 'a',
        path: 'a',
        label: 'a',
        sourceDuration: 20,
        outPoint: 20,
        track: 1,
      );
      live.setProject(EditProject([video, audio]));
      await live.seek(2);
      final audioSeeks = sources['a']!.seeks;
      await live.previewTrimEnd(
        EditProject([video.copyWith(outPoint: 8), audio]),
        8,
      );
      expect(sources['a']!.seeks, audioSeeks);
      expect(sources['v']!.position, closeTo(7.999, .0001));
      await live.seek(8, beforeBoundary: true);
      expect(sources['a']!.seeks, audioSeeks + 1);
      expect(sources['a']!.position, closeTo(7.999, .0001));
      live.dispose();
    },
  );
  test(
    'trim preview retains the current video and decoder while seeking',
    () async {
      final source = _Source();
      var created = 0;
      final live = EditLivePreview(
        sourceFactory: (_) {
          created++;
          return source;
        },
      );
      const clip = EditClip(
        id: 'v',
        path: 'v',
        label: 'v',
        sourceDuration: 20,
        outPoint: 10,
      );
      live.setProject(EditProject([clip]));
      await live.seek(2);
      source.seekReady = Completer<void>();
      final pending = live.previewTrimEnd(
        EditProject([clip.copyWith(outPoint: 8)]),
        8,
      );
      await Future<void>.delayed(Duration.zero);
      expect(live.currentVideo?.id, 'v');
      expect(source.disposed, isFalse);
      expect(created, 1);
      source.seekReady!.complete();
      await pending;
      expect(live.position, 8);
      expect(source.position, closeTo(7.999, .0001));
      expect(created, 1);
      await live.previewTrimEnd(EditProject([clip.copyWith(outPoint: 6)]), 6);
      expect(live.currentVideo?.id, 'v');
      expect(created, 1);
      expect(source.position, closeTo(5.999, .0001));
      live.dispose();
    },
  );
  test(
    'top layer wins overlaps, lower layer resumes and reordered priority matches',
    () async {
      final sources = <String, _Source>{};
      final live = EditLivePreview(
        sourceFactory: (c) => sources[c.id] = _Source(),
      );
      final project = EditProject([
        const EditClip(
          id: 'bottom',
          path: 'same',
          label: 'B',
          sourceDuration: 40,
          outPoint: 30,
          start: 15,
          track: 2,
          isVideo: true,
        ),
        const EditClip(
          id: 'top',
          path: 'same',
          label: 'A',
          sourceDuration: 40,
          outPoint: 30,
        ),
        const EditClip(
          id: 'music',
          path: 'audio',
          label: 'Music',
          sourceDuration: 60,
          outPoint: 60,
          track: 1,
        ),
      ]);
      live.setProject(project);
      expect(live.rangeEnd, 45);
      await live.seek(20);
      expect(live.currentVideo?.id, 'top');
      expect(sources.containsKey('bottom'), isFalse);
      await live.seek(35);
      expect(live.currentVideo?.id, 'bottom');
      expect(sources['bottom']!.position, 20);
      expect(sources['top']!.disposed, isTrue);
      live.setProject(project.reorderTrack(2, up: true));
      await live.seek(20);
      expect(live.currentVideo?.id, 'bottom');
      expect(sources['bottom']!.position, 5);
      live.dispose();
    },
  );
  test(
    'negative audio starts preview at the corresponding source time',
    () async {
      final sources = <String, _Source>{};
      final live = EditLivePreview(
        sourceFactory: (c) => sources[c.id] = _Source(),
      );
      live.setProject(
        EditProject([
          const EditClip(
            id: 'v',
            path: 'v',
            label: 'v',
            sourceDuration: 10,
            outPoint: 10,
          ),
          const EditClip(
            id: 'a',
            path: 'a',
            label: 'a',
            sourceDuration: 20,
            inPoint: 2,
            outPoint: 15,
            start: -5,
            track: 1,
          ),
        ]),
      );
      await live.seek(0);
      expect(sources['a']!.position, 7);
      await live.seek(9);
      expect(sources['a']!.playing, isFalse);
      live.dispose();
    },
  );
  for (final requestLongAudioRange in [false, true]) {
    test(
      'video EOF cuts long audio at video end (request audio range=$requestLongAudioRange)',
      () async {
        final sources = <String, _Source>{};
        final live = EditLivePreview(
          sourceFactory: (c) =>
              sources[c.id] = (_Source()..nativeEnd = c.isVideo ? .14 : .4),
        );
        live.setProject(
          EditProject([
            const EditClip(
              id: 'v',
              path: 'v',
              label: 'v',
              sourceDuration: .16,
              outPoint: .16,
            ),
            const EditClip(
              id: 'a',
              path: 'a',
              label: 'a',
              sourceDuration: .4,
              outPoint: .4,
              track: 1,
            ),
          ]),
        );
        final end = requestLongAudioRange ? .4 : .16;
        live.setPlaybackRange(0, end);
        await live.play();
        await Future<void>.delayed(const Duration(milliseconds: 260));
        expect(live.playing, isFalse);
        expect(live.position, .16);
        expect(live.rangeEnd, .16);
        expect(sources['a']!.playing, isFalse);
        live.dispose();
      },
    );
  }
  test(
    'Media3 master runs without repeated video seeks or unchanged volume calls',
    () async {
      final source = _Source();
      final live = EditLivePreview(sourceFactory: (_) => source);
      live.setProject(
        EditProject([
          const EditClip(
            id: 'v',
            path: 'v',
            label: 'v',
            sourceDuration: 10,
            outPoint: 10,
          ),
        ]),
      );
      await live.play();
      final seeks = source.seeks, volumes = source.volumeChanges;
      await Future<void>.delayed(const Duration(milliseconds: 420));
      expect(source.seeks, seeks);
      expect(source.volumeChanges, volumes);
      expect(live.position, greaterThan(.3));
      await live.pause();
      live.dispose();
    },
  );
  test(
    'seeking clamps to handles and right boundary never shows the next clip',
    () async {
      final sources = <String, _Source>{};
      final live = EditLivePreview(
        sourceFactory: (c) => sources[c.id] = _Source(),
      );
      live.setProject(
        EditProject([
          const EditClip(
            id: 'v',
            path: 'v',
            label: 'v',
            sourceDuration: 10,
            outPoint: 5,
          ),
          const EditClip(
            id: 'next',
            path: 'next',
            label: 'next',
            sourceDuration: 10,
            outPoint: 5,
            start: 5,
          ),
        ]),
      );
      live.setPlaybackRange(2, 5);
      await live.seek(-5);
      expect(live.position, 2);
      expect(sources['v']!.position, 2);
      await live.seek(50);
      expect(live.position, 5);
      expect(live.currentVideo?.id, 'v');
      expect(sources['v']!.position, closeTo(4.999, .0001));
      await live.play();
      expect(live.position, closeTo(2, .02));
      await live.pause();
      live.dispose();
    },
  );
  test(
    'playback stops at right handle even if project continues beyond it',
    () async {
      final source = _Source();
      final live = EditLivePreview(sourceFactory: (_) => source);
      live.setProject(
        EditProject([
          const EditClip(
            id: 'v',
            path: 'v',
            label: 'v',
            sourceDuration: 10,
            outPoint: 10,
          ),
        ]),
      );
      live.setPlaybackRange(2, 2.08);
      await live.seek(2);
      await live.play();
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(live.playing, isFalse);
      expect(source.playing, isFalse);
      expect(live.position, 2.08);
      expect(source.position, closeTo(2.079, .0001));
      live.dispose();
    },
  );
  test(
    'live transport seeks trims and audio offsets, shows gaps, applies fades',
    () async {
      final sources = <String, _Source>{};
      final live = EditLivePreview(
        sourceFactory: (c) => sources[c.id] = _Source(),
      );
      final project = EditProject([
        const EditClip(
          id: 'v',
          path: 'v',
          label: 'v',
          sourceDuration: 20,
          inPoint: 4,
          outPoint: 10,
          start: 2,
          fadeIn: 2,
        ),
        const EditClip(
          id: 'a',
          path: 'a',
          label: 'a',
          sourceDuration: 20,
          inPoint: 5,
          outPoint: 9,
          start: 3,
          track: 1,
          volume: .5,
        ),
      ]);
      live.setProject(project);
      await live.seek(3);
      expect(sources['v']!.position, 5);
      expect(sources['a']!.position, 5);
      expect(sources['v']!.gain, .5);
      expect(live.videoOpacity, .5);
      await live.play();
      expect(sources.values.every((s) => s.playing), isTrue);
      await live.seek(1);
      expect(live.currentVideo, isNull);
      expect(sources.values.any((s) => s.playing), isFalse);
      live.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(sources.values.every((s) => s.disposed), isTrue);
    },
  );
  test('pause while opening media prevents delayed autoplay', () async {
    final source = _Source()..ready = Completer<void>();
    final live = EditLivePreview(sourceFactory: (_) => source);
    live.setProject(
      EditProject([
        const EditClip(
          id: 'v',
          path: 'v',
          label: 'v',
          sourceDuration: 10,
          outPoint: 10,
        ),
      ]),
    );
    final playing = live.play();
    await Future<void>.delayed(Duration.zero);
    final paused = live.pause();
    source.ready!.complete();
    await playing;
    await paused;
    expect(live.playing, isFalse);
    expect(source.playing, isFalse);
    live.dispose();
  });
}
