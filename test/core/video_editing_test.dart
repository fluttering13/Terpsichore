import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/video_editing/edit_project.dart';
import 'package:terpsichore/core/video_editing/edit_render_plan.dart';
import 'package:terpsichore/core/video_editing/music_alignment.dart';
import 'package:terpsichore/core/video_editing/alignment_placement.dart';

EditClip clip(
  String id, {
  double start = 0,
  double duration = 10,
  int track = 0,
}) => EditClip(
  id: id,
  path: '$id.mp4',
  label: id,
  sourceDuration: 60,
  inPoint: 2,
  outPoint: 2 + duration,
  start: start,
  track: track,
);

void main() {
  test(
    'layer priority, union duration and saved media types survive reordering',
    () {
      final a = clip('A', duration: 30);
      final b = clip(
        'B',
        start: 15,
        duration: 30,
        track: 2,
      ).copyWith(isVideo: true);
      final music = clip('music', duration: 58, track: 1);
      final project = EditProject([b, music, a]);
      expect(project.videoDuration, 45);
      expect(project.videoAt(20)?.id, 'A');
      expect(project.videoAt(35)?.id, 'B');
      expect(project.videoAt(45), isNull);
      final moved = project.reorderTrack(2, up: true);
      expect(moved.videoAt(20)?.id, 'B');
      expect(moved.videoDuration, 45);
      expect(moved.clips.firstWhere((c) => c.id == 'music').track, 1);
      final restored = EditProject.fromJson(
        jsonDecode(jsonEncode(moved.toJson())) as Map<String, dynamic>,
      );
      expect(restored.videoAt(20)?.id, 'B');
      expect(restored.clips.where((c) => c.isVideo).length, 2);
      final old = a.toJson()..remove('isVideo');
      expect(EditClip.fromJson(old).isVideo, isTrue);
      final aligned = alignedAudioClip(
        project,
        b,
        music,
        const MusicMatch(5, 10, .9, 8),
      );
      expect(
        aligned.start,
        10,
      ); // Music 10s matches project 20s (B starts at 15s).
    },
  );
  test(
    'remove a leading or interior gap ripples only the chosen track, with undo',
    () {
      final project = EditProject([
        clip('A', duration: 5),
        clip('B', start: 8, duration: 4),
        clip('C', start: 15, duration: 5),
        clip('audio', start: -2, duration: 20, track: 1),
      ]);
      expect(project.gapAt(0, 6), (start: 5.0, end: 8.0));
      expect(project.gapAt(0, 3), isNull);
      expect(project.gapAt(0, 22), isNull);
      final history = EditHistory()..project = project;
      history.commit(project.removeGap(0, 6));
      expect(history.project.clips.map((c) => c.start), [0, 5, 12, -2]);
      expect(history.project.clips[1].inPoint, project.clips[1].inPoint);
      history.undo();
      expect(history.project, project);
      final leading = EditProject([clip('late', start: 3)]).removeGap(0, 1);
      expect(leading.clips.single.start, 0);
    },
  );
  test(
    'audio track reorder moves all split pieces without changing timing',
    () {
      final project = EditProject([
        clip('v'),
        clip('a', track: 1),
        clip('b', track: 2),
      ]).split('b', 5, 'b2');
      final moved = project.reorderTrack(2, up: true);
      expect(moved.clips.where((c) => c.track == 1).map((c) => c.id), [
        'b',
        'b2',
      ]);
      expect(moved.clips.last.start, 5);
      expect(moved.clips.last.isVideo, isFalse);
      expect(moved.clips.first.track, 0);
    },
  );
  test(
    'alignment moves original audio across zero without trimming or duplicating it',
    () {
      final v = clip('v', start: 5);
      final a = clip(
        'a',
        duration: 30,
        track: 1,
      ).copyWith(volume: .4, fadeIn: 1);
      final project = EditProject([v, a]);
      final aligned = alignedAudioClip(
        project,
        v,
        a,
        const MusicMatch(2, 12, .8, 8),
      );
      expect(aligned.start, -5);
      expect(aligned.id, a.id);
      expect(aligned.inPoint, a.inPoint);
      expect(aligned.outPoint, a.outPoint);
      expect(aligned.volume, .4);
      expect(aligned.fadeIn, 1);
      expect(project.update(aligned).clips.length, 2);
      expect(aligned.start + 12, v.start + 2);
      expect(
        () => project.update(v.copyWith(start: -1)),
        throwsFormatException,
      );
      final graph = editRenderArguments(project.update(aligned), 'out.mp4');
      expect(
        graph.join(' '),
        contains('atrim=start=5.000000,asetpts=PTS-STARTPTS,adelay=0'),
      );
      final overlap = EditProject([v, a, clip('other', start: 31, track: 1)]);
      final shifted = alignedAudioClip(
        overlap,
        v,
        a,
        const MusicMatch(2, 0, .8, 8),
      );
      expect(shifted.track, 2);
      expect(overlap.update(shifted).clips.length, 3);
    },
  );
  test('mute remembers volume across save, split and replacement', () {
    final original = clip('audio', track: 1).copyWith(volume: .4);
    final muted = original.toggleMute();
    expect(muted.volume, 0);
    final restored = EditClip.fromJson(
      jsonDecode(jsonEncode(muted.toJson())) as Map<String, dynamic>,
    );
    expect(restored.toggleMute().volume, .4);
    final split = EditProject([muted]).split('audio', 5, 'second');
    expect(split.clips.last.toggleMute().volume, .4);
    final replaced = EditProject([
      muted,
    ]).replace('audio', clip('new', track: 1));
    expect(replaced.clips.single.toggleMute().volume, .4);
  });
  test(
    'edge handles keep the opposite edge fixed and clamp to neighbors and source',
    () {
      final c = clip('a', start: 5);
      final project = EditProject([
        clip('before', duration: 3),
        c,
        clip('after', start: 17),
      ]);
      final left = project.trimEdge(c, left: true, delta: 2);
      expect(left.start, 7);
      expect(left.inPoint, 4);
      expect(left.end, c.end);
      final right = project.trimEdge(c, left: false, delta: -2);
      expect(right.start, c.start);
      expect(right.outPoint, 10);
      expect(project.trimEdge(c, left: true, delta: -100).start, 3);
      expect(project.trimEdge(c, left: false, delta: 100).end, 17);
      final short = project.trimEdge(
        c.copyWith(fadeIn: 4, fadeOut: 4),
        left: true,
        delta: 100,
      );
      expect(short.duration, closeTo(.05, .0001));
      expect(() => project.update(short), returnsNormally);
    },
  );
  test(
    'split retains source offsets; deletion preserves subsequent placement',
    () {
      final project = EditProject([
        clip('a', start: 5),
        clip('b', start: 20),
      ]).split('a', 8, 'a2');
      expect(project.clips[0].outPoint, 5);
      expect(project.clips[1].inPoint, 5);
      expect(project.clips[1].start, 8);
      expect(project.clips[1].end, 15);
      final removed = project.delete('a');
      expect(removed.clips.map((c) => c.start), [8, 20]);
      expect(() => project.split('a', 5, 'bad'), throwsFormatException);
    },
  );
  test(
    'replacement ripples only the same track and never closes short gaps',
    () {
      final p = EditProject([
        clip('a'),
        clip('b', start: 12),
        clip('music', track: 1),
      ]);
      final longer = p.replace('a', clip('new', duration: 15));
      expect(longer.clips.map((c) => c.start), [0, 17, 0]);
      expect(longer.clips.first.id, 'a');
      final shorter = p.replace('a', clip('new', duration: 5));
      expect(shorter.clips[1].start, 12);
    },
  );
  test('validation prevents overlaps, invalid trim, NaN and invalid fades', () {
    expect(
      () => EditProject([clip('a'), clip('b', start: 9)]),
      throwsFormatException,
    );
    expect(
      () => EditProject([clip('a').copyWith(start: double.nan)]),
      throwsFormatException,
    );
    expect(
      () => EditProject([clip('a').copyWith(outPoint: 70)]),
      throwsFormatException,
    );
    expect(
      () => EditProject([clip('a').copyWith(fadeIn: 8, fadeOut: 8)]),
      throwsFormatException,
    );
    expect(EditProject([clip('a'), clip('b', track: 1)]).duration, 10);
  });
  test('undo, redo and JSON preserve edits and linked original volume', () {
    final h = EditHistory();
    h.commit(EditProject([clip('a').copyWith(volume: 0, fadeIn: 1)]));
    h.commit(h.project.delete('a'));
    h.undo();
    expect(h.project.clips.single.volume, 0);
    final restored = EditProject.fromJson(
      jsonDecode(jsonEncode(h.project.toJson())) as Map<String, dynamic>,
    );
    expect(restored.clips.single.fadeIn, 1);
    h.redo();
    expect(h.project.clips, isEmpty);
    h.undo();
    h.commit(h.project.add(clip('b', track: 1)));
    expect(h.canRedo, isFalse);
  });
  test(
    'render keeps black gaps and delayed audio, omits missing audio streams',
    () {
      final p = EditProject([
        const EditClip(
          id: 'v',
          path: 'a b.mp4',
          label: 'v',
          sourceDuration: 5,
          outPoint: 5,
          start: 3,
          hasAudio: false,
        ),
        clip('music', track: 1, start: 2).copyWith(fadeOut: 1),
      ]);
      final args = editRenderArguments(p, 'out.mp4');
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(args, contains('a b.mp4'));
      expect(graph, contains('color=c=black'));
      expect(graph, isNot(contains('[0:a:0]')));
      expect(graph, contains('adelay=2000:all=1'));
      expect(graph, contains('afade=t=out:st=9.000000'));
      expect(args[args.indexOf('-t') + 1], '8.000000');
    },
  );
  test(
    'fingerprints find a cropped recording despite gain, echo and noise',
    () {
      final random = math.Random(42);
      final notes = List.generate(80, (_) => 180 + random.nextInt(2200));
      final source = Float32List(8000 * 24);
      for (var i = 0; i < source.length; i++) {
        final t = i / 8000;
        final note = notes[(t / .3).floor()];
        source[i] =
            (.6 * math.sin(2 * math.pi * note * t) +
                .2 * math.sin(2 * math.pi * note * .5 * t)) *
            (.7 + .3 * math.sin(t * 13));
      }
      final recording = Float32List(8000 * 10);
      for (var i = 0; i < recording.length; i++) {
        final j = i + 8000 * 6 + 592; // Non-grid 6.074-second source offset.
        recording[i] =
            source[j] * .4 +
            source[j - 320] * .08 +
            (random.nextDouble() - .5) * .025;
      }
      final matches = MusicFingerprint.alignPcm(recording, source);
      expect(matches, isNotEmpty);
      expect(
        matches.first.audioOffset - matches.first.videoOffset,
        closeTo(6.074, .03),
      );
      expect(matches.first.score, greaterThan(.4));
    },
  );
  test('silence and too-short samples do not produce candidates', () {
    final silent = MusicFingerprint.extract(Float32List(8000 * 8));
    expect(MusicFingerprint.match(silent, silent), isEmpty);
    expect(MusicFingerprint.match(silent.take(10).toList(), silent), isEmpty);
  });
}
