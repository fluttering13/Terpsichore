// Standalone integration check: generates media, renders all supported containers,
// verifies a deleted gap remains black and silent, and checks soundtrack timing.
import 'dart:convert';
import 'dart:io';
import 'package:terpsichore/core/video_conversion/video_conversion.dart';
import 'package:terpsichore/core/video_editing/edit_project.dart';
import 'package:terpsichore/core/video_editing/edit_render_plan.dart';
import 'package:terpsichore/core/video_editing/audio_import.dart';

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('terpsichore_edit_verify_');
  Future<void> run(List<String> args) async {
    final result = await Process.run('ffmpeg', [
      '-hide_banner',
      '-loglevel',
      'error',
      ...args,
    ]);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
  }

  try {
    final video = '${dir.path}/video with spaces.mp4';
    final audio = '${dir.path}/sound.wav';
    await run([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'color=c=red:s=160x120:r=25:d=2',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      video,
    ]);
    await run([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=2',
      audio,
    ]);
    final withAudio = '${dir.path}/video with audio.mp4';
    final extracted = '${dir.path}/extracted.m4a';
    await run([
      '-y',
      '-i',
      video,
      '-i',
      audio,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c:v',
      'copy',
      '-c:a',
      'aac',
      '-shortest',
      withAudio,
    ]);
    await run(extractEditorAudioArguments(withAudio, extracted));
    final extractedProbe = await Process.run('ffprobe', [
      '-v',
      'error',
      '-show_streams',
      '-show_format',
      '-of',
      'json',
      extracted,
    ]);
    if (extractedProbe.exitCode != 0) {
      throw StateError('${extractedProbe.stderr}');
    }
    final extractedInfo =
        jsonDecode(extractedProbe.stdout as String) as Map<String, dynamic>;
    final extractedStreams = extractedInfo['streams'] as List;
    if (extractedStreams.length != 1 ||
        extractedStreams.single['codec_type'] != 'audio') {
      throw StateError('Video import must produce an audio-only file');
    }
    if ((double.parse(extractedInfo['format']['duration'] as String) - 2)
            .abs() >
        .1) {
      throw StateError('Extracted audio duration differs from the original');
    }
    stdout.writeln('Video audio import: audio-only M4A, duration preserved OK');
    final blue = '${dir.path}/blue.mp4';
    await run([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'color=c=blue:s=160x120:r=25:d=2',
      '-i',
      audio,
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-shortest',
      blue,
    ]);
    final layers = EditProject([
      EditClip(
        id: 'lower',
        path: blue,
        label: 'blue',
        sourceDuration: 2,
        outPoint: 2,
        start: .5,
        track: 2,
        isVideo: true,
      ),
      EditClip(
        id: 'upper',
        path: video,
        label: 'red',
        sourceDuration: 2,
        outPoint: 1.5,
        hasAudio: false,
      ),
    ]);
    for (final reorder in [false, true]) {
      final output = '${dir.path}/layers-$reorder.mp4';
      await run(
        editRenderArguments(
          reorder ? layers.reorderTrack(2, up: true) : layers,
          output,
          width: 160,
          height: 120,
          fps: 25,
        ),
      );
      final probe = await Process.run('ffprobe', [
        '-v',
        'error',
        '-show_format',
        '-of',
        'json',
        output,
      ]);
      final duration = double.parse(
        jsonDecode(probe.stdout as String)['format']['duration'] as String,
      );
      if ((duration - 2.5).abs() > .1) {
        throw StateError('Layers must end at union duration');
      }
      for (final time in ['1.0', '2.0']) {
        final frame = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-ss',
          time,
          '-i',
          output,
          '-frames:v',
          '1',
          '-f',
          'rawvideo',
          '-pix_fmt',
          'rgb24',
          '-',
        ], stdoutEncoding: null);
        if (frame.exitCode != 0) throw StateError('${frame.stderr}');
        final pixels = frame.stdout as List<int>;
        final expectBlue = reorder || time == '2.0';
        if (pixels.length < 3 ||
            (expectBlue
                ? pixels[2] < 200 || pixels[0] > 20
                : pixels[0] < 200 || pixels[2] > 20)) {
          throw StateError(
            'Wrong visible layer at $time after reorder=$reorder',
          );
        }
        final sound = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-ss',
          time,
          '-i',
          output,
          '-t',
          '0.1',
          '-vn',
          '-f',
          's16le',
          '-ac',
          '1',
          '-',
        ], stdoutEncoding: null);
        if (sound.exitCode != 0) throw StateError('${sound.stderr}');
        final samples = sound.stdout as List<int>;
        if (samples.isEmpty || samples.any((b) => b != 0) != expectBlue) {
          throw StateError(
            'Hidden video audio is not suppressed at $time after reorder=$reorder',
          );
        }
      }
    }
    stdout.writeln(
      'Layered video: union duration, top priority, hidden audio, reorder and lower-layer resume OK',
    );
    final negativeOutput = '${dir.path}/negative-start.mp4';
    final negativeProject = EditProject([
      EditClip(
        id: 'v',
        path: video,
        label: 'v',
        sourceDuration: 2,
        outPoint: 2,
        hasAudio: false,
      ),
      EditClip(
        id: 'a',
        path: extracted,
        label: 'a',
        sourceDuration: 2,
        outPoint: 2,
        start: -1,
        track: 1,
      ),
    ]);
    await run(
      editRenderArguments(
        negativeProject,
        negativeOutput,
        width: 160,
        height: 120,
      ),
    );
    Future<bool> soundAt(String start) async {
      final result = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-ss',
        start,
        '-i',
        negativeOutput,
        '-t',
        '0.2',
        '-vn',
        '-f',
        's16le',
        '-ac',
        '1',
        '-',
      ], stdoutEncoding: null);
      if (result.exitCode != 0) throw StateError('${result.stderr}');
      final bytes = result.stdout as List<int>;
      if (bytes.isEmpty) throw StateError('No audio samples');
      return bytes.any((b) => b != 0);
    }

    if (!await soundAt('0.2') || await soundAt('1.5')) {
      throw StateError(
        'Negative placement did not crop the leading audio at timeline zero',
      );
    }
    stdout.writeln(
      'Negative audio start: audible from zero, silence after its shifted end OK',
    );
    final project = EditProject([
      EditClip(
        id: 'v1',
        path: video,
        label: 'v',
        sourceDuration: 2,
        outPoint: 1,
        hasAudio: false,
      ),
      EditClip(
        id: 'v2',
        path: video,
        label: 'v',
        sourceDuration: 2,
        inPoint: 1,
        outPoint: 2,
        start: 2,
        hasAudio: false,
        fadeOut: .2,
      ),
      EditClip(
        id: 'a1',
        path: extracted,
        label: 'a',
        sourceDuration: 2,
        outPoint: 2, // Audio ends at 4s; the video must still end at 3s.
        start: 2,
        track: 1,
      ),
    ]);
    for (final format in VideoOutputFormat.values) {
      final output = '${dir.path}/out.${format.extension}';
      await run(
        editRenderArguments(
          project,
          output,
          width: 160,
          height: 120,
          fps: 25,
          format: format,
          codec: format == VideoOutputFormat.avi
              ? VideoCodec.mpeg4
              : VideoCodec.h264,
        ),
      );
      final probe = await Process.run('ffprobe', [
        '-v',
        'error',
        '-show_format',
        '-show_streams',
        '-of',
        'json',
        output,
      ]);
      final data = jsonDecode(probe.stdout as String) as Map<String, dynamic>;
      final duration = double.parse(data['format']['duration'] as String);
      if ((duration - 3).abs() > .1) {
        throw StateError('Wrong duration: $duration');
      }
      final streams = data['streams'] as List;
      if (!streams.any((s) => s['codec_type'] == 'audio')) {
        throw StateError('Missing audio');
      }
      final gap = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-ss',
        '1.5',
        '-i',
        output,
        '-frames:v',
        '1',
        '-f',
        'rawvideo',
        '-pix_fmt',
        'rgb24',
        '-',
      ], stdoutEncoding: null);
      final bytes = gap.stdout as List<int>;
      if (bytes.isEmpty || bytes.reduce((a, b) => a + b) / bytes.length > 8) {
        throw StateError('Gap not black');
      }
      final before = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-ss',
        '1.2',
        '-i',
        output,
        '-t',
        '0.4',
        '-vn',
        '-f',
        's16le',
        '-ac',
        '1',
        '-',
      ], stdoutEncoding: null);
      if (before.exitCode != 0) throw StateError('${before.stderr}');
      if ((before.stdout as List<int>).any((b) => b != 0)) {
        throw StateError('Audio gap not silent');
      }
      final during = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-ss',
        '2.3',
        '-i',
        output,
        '-t',
        '0.4',
        '-vn',
        '-f',
        's16le',
        '-ac',
        '1',
        '-',
      ], stdoutEncoding: null);
      if (during.exitCode != 0) throw StateError('${during.stderr}');
      if (!(during.stdout as List<int>).any((b) => b != 0)) {
        throw StateError('Delayed soundtrack missing');
      }
      stdout.writeln(
        '${format.label}: 3-second composition, black/silent gap, delayed audio OK',
      );
    }
  } finally {
    await dir.delete(recursive: true);
  }
}
