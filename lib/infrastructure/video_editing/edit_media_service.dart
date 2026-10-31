import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/video_conversion/video_conversion.dart';
import '../../core/video_editing/edit_project.dart';
import '../../core/video_editing/audio_import.dart';
import '../../core/video_editing/edit_render_plan.dart';
import '../../core/video_editing/music_alignment.dart';
import '../video_conversion/ffmpeg_video_converter.dart';
import '../../core/saved_projects/saved_project.dart';
import '../saved_projects/local_saved_project_store.dart';

enum EditImportSource { gallery, files }

class EditMediaService {
  int? _session;
  bool _cancelled = false;
  Future<void> cancel() async {
    _cancelled = true;
    final id = _session;
    if (id != null) await FFmpegKit.cancel(id);
  }

  void begin() {
    _cancelled = false;
  }

  Future<Directory> _folder() async => Directory(
    '${(await getApplicationDocumentsDirectory()).path}/video_editor',
  )..createSync(recursive: true);

  Future<EditClip?> pick({
    required bool video,
    required int track,
    EditImportSource source = EditImportSource.files,
  }) async {
    String inputPath;
    String inputName;
    if (source == EditImportSource.gallery) {
      final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
      if (picked == null) return null;
      inputPath = picked.path;
      inputName = picked.name;
    } else {
      final picked = await FilePicker.pickFile(
        type: video ? FileType.video : FileType.custom,
        allowedExtensions: video
            ? null
            : [
                'mp3',
                'wav',
                'm4a',
                'aac',
                'flac',
                'ogg',
                'opus',
                'mp4',
                'mov',
                'mkv',
                'webm',
                'avi',
                'm4v',
                '3gp',
                'mts',
                'm2ts',
              ],
      );
      if (picked?.path == null) return null;
      inputPath = picked!.path!;
      inputName = picked.name;
    }
    final info = (await FFprobeKit.getMediaInformation(
      inputPath,
    )).getMediaInformation();
    final duration = double.tryParse(info?.getDuration() ?? '');
    final hasVideo =
        info?.getStreams().any((s) => s.getType() == 'video') ?? false;
    final hasAudio =
        info?.getStreams().any((s) => s.getType() == 'audio') ?? false;
    if (!video && info != null && !hasAudio) {
      throw const FormatException('這個檔案沒有音軌，請選擇有聲音的影片或音檔');
    }
    if (duration == null ||
        !duration.isFinite ||
        duration < .04 ||
        (video ? !hasVideo : !hasAudio)) {
      throw const FormatException('無法讀取素材，請選擇有效的影片或音檔');
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final extension = inputName
        .split('.')
        .last
        .replaceAll(RegExp('[^a-zA-Z0-9]'), '');
    if (_cancelled) throw const FormatException('已取消');
    final extractAudio = !video && hasVideo;
    final path =
        '${(await _folder()).path}/$id.${extractAudio ? 'm4a' : extension}';
    var sourceDuration = duration;
    if (extractAudio) {
      try {
        await _run(extractEditorAudioArguments(inputPath, path));
        final audioInfo = (await FFprobeKit.getMediaInformation(
          path,
        )).getMediaInformation();
        final seconds = double.tryParse(audioInfo?.getDuration() ?? '');
        if (seconds == null || !seconds.isFinite || seconds < .04) {
          throw const FormatException('無法讀取影片中的音軌');
        }
        sourceDuration = seconds;
      } catch (_) {
        final partial = File(path);
        if (await partial.exists()) await partial.delete();
        rethrow;
      }
    } else {
      await File(inputPath).copy(path);
    }
    return EditClip(
      id: id,
      path: path,
      label: inputName,
      sourceDuration: sourceDuration,
      outPoint: sourceDuration,
      track: track,
      isVideo: video,
      hasAudio: hasAudio,
    );
  }

  Future<EditProject?> load() async {
    final file = File('${(await _folder()).path}/draft.json');
    if (!await file.exists()) return null;
    return EditProject.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
  }

  Future<void> save(EditProject project) async {
    final path = '${(await _folder()).path}/draft.json';
    final temporary = File('$path.tmp');
    await temporary.writeAsString(jsonEncode(project.toJson()), flush: true);
    await temporary.rename(path);
  }

  Future<void> validateProjectMedia(EditProject project) async {
    final checked = <String>{};
    for (final clip in project.clips) {
      if (checked.add(clip.path) && !await File(clip.path).exists()) {
        throw FormatException('找不到素材 / Missing media: ${clip.label}');
      }
    }
  }

  Future<SavedProject> saveNamedProject({
    String? id,
    required String name,
    required EditProject project,
    required Map<String, Object?> settings,
  }) async {
    // Imports already live in app documents/video_editor and are not deleted
    // when creating a new draft or removing a clip. Named projects reuse those
    // durable files instead of copying large videos on every save.
    await validateProjectMedia(project);
    return LocalSavedProjectStore.instance.save(
      id: id,
      name: name,
      mode: SavedProjectMode.videoEditing,
      data: {'project': project.toJson(), ...settings},
    );
  }

  Future<void> _run(
    List<String> args, {
    double? duration,
    void Function(double)? progress,
  }) async {
    if (_cancelled) throw const FormatException('已取消');
    final done = Completer<FFmpegSession>();
    final running = await FFmpegKit.executeWithArgumentsAsync(
      args,
      done.complete,
      null,
      (s) {
        if (duration != null) {
          progress?.call((s.getTime() / 1000 / duration).clamp(0, .99));
        }
      },
    );
    _session = running.getSessionId();
    if (_cancelled) await FFmpegKit.cancel(_session!);
    final session = await done.future;
    _session = null;
    if (_cancelled || ReturnCode.isCancel(await session.getReturnCode())) {
      throw const FormatException('已取消');
    }
    if (!ReturnCode.isSuccess(await session.getReturnCode())) {
      throw const FormatException('媒體處理失敗，請確認素材可以播放，或改用其他格式');
    }
    progress?.call(1);
  }

  Future<String> render(
    EditProject project, {
    bool preview = false,
    VideoOutputFormat format = VideoOutputFormat.mp4,
    VideoCodec codec = VideoCodec.h264,
    VideoQuality quality = VideoQuality.balanced,
    VideoResolution resolution = VideoResolution.p1080,
    int fps = 30,
    void Function(double)? progress,
  }) async {
    final first = project.clips.firstWhere((c) => c.isVideo);
    final info = await const FfmpegVideoConverter().inspect(first.path);
    final dimensions = (preview ? VideoResolution.p720 : resolution)
        .outputDimensions(info);
    final width = math.max(2, (dimensions?.width ?? 1280) ~/ 2 * 2);
    final height = math.max(2, (dimensions?.height ?? 720) ~/ 2 * 2);
    final root = preview ? await getTemporaryDirectory() : await _folder();
    final output =
        '${root.path}/edit_${DateTime.now().microsecondsSinceEpoch}.${format.extension}';
    try {
      await _run(
        editRenderArguments(
          project,
          output,
          width: width,
          height: height,
          fps: fps,
          format: format,
          codec: codec,
          quality: preview ? VideoQuality.compact : quality,
        ),
        duration: project.videoDuration,
        progress: progress,
      );
      return output;
    } catch (_) {
      final file = File(output);
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  Future<Float32List> _pcm(EditClip c, Directory dir, String name) async {
    final output = '${dir.path}/$name.raw';
    await _run([
      '-y',
      '-ss',
      '${c.inPoint}',
      '-i',
      c.path,
      '-t',
      '${c.duration}',
      '-vn',
      '-ac',
      '1',
      '-ar',
      '8000',
      '-c:a',
      'pcm_f32le',
      '-f',
      'f32le',
      output,
    ]);
    final bytes = await File(output).readAsBytes();
    final data = ByteData.sublistView(bytes);
    final pcm = Float32List(bytes.length ~/ 4);
    for (var i = 0; i < pcm.length; i++) {
      pcm[i] = data.getFloat32(i * 4, Endian.little);
    }
    return pcm;
  }

  Future<List<MusicMatch>> align(EditClip video, EditClip audio) async {
    if (!video.hasAudio) throw const FormatException('這個影片沒有原聲，無法比對音樂');
    // Bound memory and quadratic search on mobile; users can split longer media.
    if (video.duration > 600 || audio.duration > 1200) {
      throw const FormatException('請先裁切：影片最多 10 分鐘，原聲帶最多 20 分鐘');
    }
    final dir = await (await getTemporaryDirectory()).createTemp('edit_match_');
    try {
      final v = await _pcm(video, dir, 'video');
      final a = await _pcm(audio, dir, 'audio');
      final matches = await Isolate.run(() => MusicFingerprint.alignPcm(v, a));
      if (_cancelled) throw const FormatException('已取消');
      return matches;
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
