// Opt-in release-device audit. Use a separate application ID and package the
// local A/B fixtures as flutter_assets/audit/{A,B}.mp4. Never use user projects.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import 'package:just_audio/just_audio.dart';
import 'package:camera/camera.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:terpsichore/core/ab_analysis/analysis_project.dart';
import 'package:terpsichore/core/ab_analysis/analysis_exporter.dart';
import 'package:terpsichore/core/ab_analysis/pose_alignment.dart';
import 'package:terpsichore/core/ab_analysis/pose_3d.dart';
import 'package:terpsichore/core/shared_video_playback/playback_rate.dart';
import 'package:terpsichore/core/shared_video_playback/time_range.dart';
import 'package:terpsichore/core/shared_video_playback/video_source.dart';
import 'package:terpsichore/core/video_conversion/video_conversion.dart';
import 'package:terpsichore/core/video_editing/edit_project.dart';
import 'package:terpsichore/core/saved_projects/saved_project.dart';
import 'package:terpsichore/core/music_practice/music_practice_source.dart';
import 'package:terpsichore/core/music_practice/stem_separation.dart';
import 'package:terpsichore/core/platform_download/platform_video.dart';
import 'package:terpsichore/infrastructure/analysis/ffmpeg_analysis_exporter.dart';
import 'package:terpsichore/infrastructure/analysis/movenet_analyzer.dart';
import 'package:terpsichore/infrastructure/analysis/pose_3d_analyzer.dart';
import 'package:terpsichore/infrastructure/analysis/pose_3d_exporter.dart';
import 'package:terpsichore/infrastructure/analysis/pose_3d_cache.dart';
import 'package:terpsichore/infrastructure/video_conversion/ffmpeg_video_converter.dart';
import 'package:terpsichore/infrastructure/video_editing/edit_media_service.dart';
import 'package:terpsichore/infrastructure/saved_projects/local_saved_project_store.dart';
import 'package:terpsichore/infrastructure/music_practice/ffmpeg_music_media_preparer.dart';
import 'package:terpsichore/infrastructure/music_practice/ffmpeg_music_practice_mix_builder.dart';
import 'package:terpsichore/infrastructure/music_practice/htdemucs_onnx_stem_separator.dart';
import 'package:terpsichore/infrastructure/music_practice/wav_waveform_analyzer.dart';
import 'package:terpsichore/infrastructure/platform_download/native_platform_video_downloader.dart';
import 'package:terpsichore/infrastructure/platform_download/instagram_session.dart';
import 'package:terpsichore/infrastructure/video_playback/latest_video_seeker.dart';
import 'package:terpsichore/infrastructure/video_playback/video_playback_ready.dart';
import 'package:terpsichore/entrypoints/mobile/widgets/pose_3d_view.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

final status = ValueNotifier('Release audit');
final results = <Map<String, Object?>>[];
Future<void> step(String name, Future<void> Function() body) async {
  status.value = name;
  print('RELEASE_AUDIT START $name');
  final clock = Stopwatch()..start();
  try {
    await body();
    results.add({'name': name, 'ok': true, 'ms': clock.elapsedMilliseconds});
  } catch (e, stack) {
    results.add({
      'name': name,
      'ok': false,
      'error': '$e',
      'ms': clock.elapsedMilliseconds,
    });
    print('RELEASE_AUDIT ERROR $name $e\n$stack');
  }
  print('RELEASE_AUDIT RESULT ${jsonEncode(results.last)}');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _OfflineOnly();
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: ValueListenableBuilder(
            valueListenable: status,
            builder: (_, value, _) => Text(value),
          ),
        ),
      ),
    ),
  );
  final root = await getApplicationDocumentsDirectory();
  final dir = await Directory(
    '${root.path}/release-audit',
  ).create(recursive: true);
  final a = File('${dir.path}/A.mp4'), b = File('${dir.path}/B.mp4');
  final synthetic = File('${dir.path}/source.mp4');
  const converter = FfmpegVideoConverter();
  Future<void> verifyVideo(String path, {double? seconds}) async {
    final info = await converter.inspect(path);
    check(
      (info.width ?? 0) > 0 && (info.height ?? 0) > 0,
      'Missing video dimensions',
    );
    check((info.duration?.inMilliseconds ?? 0) > 0, 'Missing video duration');
    if (seconds != null) {
      check(
        (info.duration!.inMilliseconds / 1000 - seconds).abs() < .3,
        'Unexpected duration ${info.duration}',
      );
    }
  }

  await step('fixtures_and_ffmpeg', () async {
    for (final side in ['A', 'B']) {
      final data = await rootBundle.load('audit/$side.mp4');
      await File('${dir.path}/$side.mp4').writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    }
    final job = await FFmpegKit.executeWithArguments([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=320x240:rate=30:duration=2',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=2',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      synthetic.path,
    ]);
    check(
      ReturnCode.isSuccess(await job.getReturnCode()),
      'Fixture generation failed',
    );
    await verifyVideo(synthetic.path, seconds: 2);
  });
  await step('dual_video_play_seek_speed_loop', () async {
    // Match A+B's production audio-focus policy; otherwise the second player
    // interrupts the first, even with its volume muted.
    final players = [
      VideoPlayerController.file(
        a,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      ),
      VideoPlayerController.file(
        b,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      ),
    ];
    try {
      await Future.wait(players.map((p) => p.initialize()));
      for (final p in players) {
        await p.setVolume(0);
        await p.setPlaybackSpeed(.5);
        final seeker = LatestVideoSeeker(p);
        await Future.wait([
          seeker.seekWhileDragging(const Duration(milliseconds: 100)),
          seeker.seekWhileDragging(const Duration(milliseconds: 400)),
          seeker.endUserScrub(),
        ]);
        check(
          (p.value.position.inMilliseconds - 400).abs() < 80,
          'Seek did not settle',
        );
        seeker.dispose();
      }
      await startVideoPlaybackTogether(players, isActive: () => true);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      for (final p in players) {
        check((await p.position)!.inMilliseconds > 500, 'Playback stalled');
        await p.pause();
        await p.setLooping(true);
        await p.seekTo(p.value.duration - const Duration(milliseconds: 100));
        await p.setPlaybackSpeed(1);
        await p.play();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        check(
          (await p.position)! <
              p.value.duration - const Duration(milliseconds: 100),
          'Loop did not restart',
        );
      }
    } finally {
      await Future.wait(players.map((p) => p.dispose()));
    }
  });
  for (final format in VideoOutputFormat.values) {
    await step('convert_${format.name}', () async {
      final out = await converter.convert(
        inputPath: synthetic.path,
        outputFormat: format,
        quality: VideoQuality.compact,
        codec: format.supportedCodecs.first,
        resolution: VideoResolution.original,
        inputDuration: const Duration(seconds: 2),
      );
      check(out is VideoConversionSucceeded, 'Conversion failed: $out');
      await verifyVideo((out as VideoConversionSucceeded).path, seconds: 2);
    });
  }
  AnalysisTrack track(String id, String path, {double rate = 1}) =>
      AnalysisTrack(
        source: VideoSource(id: id, path: path, label: id),
        mediaDuration: const Duration(seconds: 2),
        trim: TimeRange(
          start: const Duration(milliseconds: 100),
          end: const Duration(milliseconds: 900),
        ),
        rate: PlaybackRate.ab(rate),
      );
  for (final output in AnalysisOutput.values) {
    for (final audio in [
      AnalysisAudioSource.trackA,
      AnalysisAudioSource.trackB,
      AnalysisAudioSource.muted,
    ]) {
      await step('ab_export_${output.name}_${audio.name}', () async {
        final project = AnalysisProject(
          trackA: track('A', synthetic.path),
          trackB: track('B', synthetic.path, rate: .5),
          output: output,
          audioSource: audio,
        );
        final out = await const FfmpegAnalysisExporter().export(
          AnalysisExportRequest(project),
        );
        check(
          out is AnalysisExported,
          out is AnalysisExportFailed ? out.reason : 'Export unsupported',
        );
        await verifyVideo(
          (out as AnalysisExported).path,
          seconds: output == AnalysisOutput.trackBOnly ? 1.6 : .8,
        );
      });
    }
  }
  await step('editor_layers_fades_save_render', () async {
    final service = EditMediaService()..begin();
    final project = EditProject([
      EditClip(
        id: 'v1',
        path: synthetic.path,
        label: 'video',
        sourceDuration: 2,
        outPoint: 1,
        fadeIn: .1,
        fadeOut: .1,
      ),
      EditClip(
        id: 'v2',
        path: synthetic.path,
        label: 'video2',
        sourceDuration: 2,
        inPoint: 1,
        outPoint: 2,
        start: 1,
      ),
      EditClip(
        id: 'audio',
        path: synthetic.path,
        label: 'audio',
        sourceDuration: 2,
        outPoint: 2,
        track: 1,
        isVideo: false,
        volume: .3,
      ),
    ]);
    await service.save(project);
    check((await service.load())!.clips.length == 3, 'Draft lost clips');
    await service.validateProjectMedia(project);
    final path = await service.render(
      project,
      resolution: VideoResolution.original,
    );
    await verifyVideo(path, seconds: 2);
  });
  await step('saved_projects_crud_all_modes', () async {
    final store = LocalSavedProjectStore.instance;
    for (final mode in SavedProjectMode.values) {
      final saved = await store.save(
        name: 'audit',
        mode: mode,
        data: {'audit': true},
      );
      await store.rename(saved, 'renamed');
      check(
        (await store.list(mode: mode)).single.name == 'renamed',
        'Project rename failed',
      );
      await store.delete(saved.id);
      check((await store.list(mode: mode)).isEmpty, 'Project deletion failed');
    }
  });
  PreparedMusic? prepared;
  await step('music_prepare_waveform_playback', () async {
    prepared = await const FfmpegMusicMediaPreparer().prepare(
      MusicPracticeSource(
        path: synthetic.path,
        name: 'audit',
        kind: MusicPracticeInputKind.video,
      ),
      onProgress: (_) {},
    );
    final waveform = await const WavWaveformAnalyzer().analyze(
      prepared!.originalWavPath,
    );
    check(waveform.any((v) => v > .1), 'Silent waveform for sine input');
    final player = AudioPlayer();
    try {
      await player.setFilePath(prepared!.originalWavPath);
      await player.setVolume(0);
      await player.setSpeed(.75);
      unawaited(player.play());
      await Future<void>.delayed(const Duration(milliseconds: 500));
      check(player.position.inMilliseconds > 100, 'Audio playback stalled');
      await player.pause();
      await player.seek(const Duration(milliseconds: 800));
    } finally {
      await player.dispose();
    }
  });
  await step('ai_alignment_parallel', () async {
    final sequences = await Future.wait(
      [a, b].map(
        (file) => MoveNetAnalyzer.forApp(isAndroid: true, trackMainPerson: true)
            .analyze(
              path: file.path,
              start: 0,
              end: 1.2,
              aspectRatio: 16 / 9,
              samplingFps: 6,
              onProgress: (_) {},
            ),
      ),
    );
    check(sequences.every((s) => s.frames.isNotEmpty), 'Missing pose frames');
    solveThunderAlignment(
      PoseAlignmentRequest(
        a: sequences[0],
        b: sequences[1],
        aStart: 0,
        aEnd: 1.2,
        aRate: 1,
        bStart: 0,
        bEnd: 1.2,
      ),
    );
  });
  await step('3d_inference_cache_shader_export', () async {
    final project = AnalysisProject(
      trackA: track('A', a.path),
      trackB: track('B', b.path),
      output: AnalysisOutput.sideBySide,
    );
    final data = await Pose3dAnalyzer().analyze(
      project,
      const Pose3dSettings(fps: 3),
      (_, _) {},
    );
    check(
      data.a.frames.any((f) => f.points != null) &&
          data.b.frames.any((f) => f.points != null),
      'Missing 3D poses',
    );
    await Pose3dCache.save(data);
    check(await Pose3dCache.load(project) != null, '3D cache reload failed');
    final out = await Pose3dExporter().export(data, Pose3dCamera(), (_) {});
    await verifyVideo(out.path, seconds: .8);
  });
  await step('camera_preview_record', () async {
    final cameras = await availableCameras();
    check(cameras.isNotEmpty, 'No cameras');
    final controller = CameraController(
      cameras.first,
      ResolutionPreset.low,
      enableAudio: true,
    );
    try {
      await controller.initialize().timeout(const Duration(seconds: 30));
      await controller.startVideoRecording();
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      final file = await controller.stopVideoRecording();
      await verifyVideo(file.path);
      await File(file.path).delete();
    } finally {
      await controller.dispose();
    }
  });
  await step('instagram_session_and_story_login_error', () async {
    const auth = NativeInstagramSession();
    check(!await auth.hasSession(), 'Test app unexpectedly has session');
    try {
      await const NativePlatformVideoDownloader().inspect(
        'https://www.instagram.com/stories/lilhow_bac/4022393760779404833',
        'audit-story',
      );
      throw StateError('Unauthenticated story accepted');
    } on DownloadException catch (e) {
      check(e.code == 'IG_LOGIN_REQUIRED', 'Unexpected code ${e.code}');
    }
  });
  await step('music_six_stem_inference_mix_cache', () async {
    final stems = await const HtdemucsOnnxStemSeparator().separate(
      prepared!,
      onProgress: (u) {
        status.value = 'Music ${u.stage.name} ${(u.progress * 100).round()}%';
      },
    );
    check(stems.paths.length == 6, 'Not six stems');
    for (final path in stems.paths.values) {
      check(await File(path).length() > 44, 'Empty stem');
    }
    final mix = await const FfmpegMusicPracticeMixBuilder().build(
      stems: stems,
      selection: {MusicStem.drums, MusicStem.vocals},
    );
    check(await File(mix).length() > 44, 'Empty mix');
    await const HtdemucsOnnxStemSeparator().separate(
      prepared!,
      onProgress: (_) {},
    );
  });
  await File('${dir.path}/report.json').writeAsString(jsonEncode(results));
  status.value =
      'Audit complete: ${results.where((r) => r['ok'] == true).length}/${results.length} passed';
  print('RELEASE_AUDIT COMPLETE ${jsonEncode(results)}');
}

class _OfflineOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => throw StateError(
    'Audit requires bundled models; HTTP download attempted',
  );
}
