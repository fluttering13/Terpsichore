import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_android/video_player_android.dart';
import '../../core/shared_video_playback/video_source.dart';
import '../../core/video_editing/edit_project.dart';
import '../video_playback/local_video_controller.dart';

abstract class EditPreviewSource {
  VideoPlayerController? get video;
  double get position;
  Future<double> readPosition();
  bool get buffering;
  bool get completed;
  Object? get error;
  Future<void> initialize();
  Future<void> seek(double seconds);
  Future<void> volume(double value);
  void play();
  Future<void> pause();
  Future<void> dispose();
}

class _NativeSource implements EditPreviewSource {
  _NativeSource(EditClip clip)
    : path = clip.path,
      video = clip.isVideo
          ? createLocalVideoController(
              VideoSource(id: clip.id, path: clip.path, label: clip.label),
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            )
          : null,
      audio = clip.isVideo
          ? null
          : AudioPlayer(
              handleInterruptions: false,
              handleAudioSessionActivation: false,
            );
  final String path;
  @override
  final VideoPlayerController? video;
  final AudioPlayer? audio;
  @override
  Object? error;
  @override
  double get position =>
      (video?.value.position ?? audio!.position).inMilliseconds / 1000;
  @override
  Future<double> readPosition() async => video == null
      ? position
      : ((await video!.position) ?? video!.value.position).inMilliseconds /
            1000;
  @override
  bool get buffering => video?.value.isBuffering ?? false;
  @override
  bool get completed =>
      video?.value.isCompleted ??
      (audio?.processingState == ProcessingState.completed);
  @override
  Future<void> initialize() async {
    if (video != null) {
      await video!.initialize();
    } else {
      await audio!.setFilePath(path);
    }
  }

  @override
  Future<void> seek(double seconds) async {
    final time = Duration(microseconds: (seconds * 1000000).round());
    if (video != null) {
      await video!.seekTo(time);
    } else {
      await audio!.seek(time);
    }
  }

  @override
  Future<void> volume(double value) async {
    // Both native preview engines accept 0..1. UI gain above one is normalized
    // across the active mix to preserve relative levels without clipping.
    if (video != null) {
      await video!.setVolume(value);
    } else {
      await audio!.setVolume(value);
    }
  }

  @override
  void play() {
    unawaited(
      (video?.play() ?? audio!.play()).catchError((Object e) {
        error = e;
      }),
    );
  }

  @override
  Future<void> pause() async {
    await (video?.pause() ?? audio!.pause());
  }

  @override
  Future<void> dispose() async {
    await (video?.dispose() ?? audio!.dispose());
  }
}

/// Shared timeline clock; source trims, gaps, linked audio and independent audio
/// are played directly. FFmpeg is only needed for export, never transport.
class EditLivePreview extends ChangeNotifier {
  EditLivePreview({EditPreviewSource Function(EditClip)? sourceFactory})
    : _factory = sourceFactory ?? _NativeSource.new;
  final EditPreviewSource Function(EditClip) _factory;
  final _sources = <String, EditPreviewSource>{};
  final _clock = Stopwatch();
  final _active = <String>{};
  final _activeClips = <String, String>{};
  final _volumes = <String, double>{};
  final _audioCorrections = <String, int>{};
  final _audioStalled = <String>{};
  EditProject _project = EditProject([]);
  Future<void> _queue = Future.value();
  Timer? _timer;
  bool _disposed = false, _playing = false, _syncing = false;
  double _base = 0;
  double _rangeStart = 0, _rangeEnd = 0;
  int _generation = 0;
  int _transport = 0;
  EditClip? currentVideo;
  Object? error;
  bool get playing => _playing;
  double get position => (_base + _clock.elapsedMicroseconds / 1000000).clamp(
    _rangeStart,
    _rangeEnd,
  );
  double get rangeStart => _rangeStart;
  double get rangeEnd => _rangeEnd;
  void setPlaybackRange(double start, double end) {
    if (!start.isFinite ||
        !end.isFinite ||
        start < 0 ||
        end < start ||
        end > _project.duration + .001) {
      throw ArgumentError('Invalid playback range');
    }
    pause();
    _rangeEnd = math.min(end, _project.videoDuration);
    _rangeStart = math.min(start, _rangeEnd);
    _base = _base.clamp(_rangeStart, _rangeEnd);
  }

  VideoPlayerController? get video =>
      currentVideo == null ? null : _sources[_key(currentVideo!)]?.video;
  double get videoOpacity =>
      currentVideo == null ? 1 : fade(currentVideo!, position);
  static double fade(EditClip c, double position) {
    final local = position - c.start;
    return math.min(
      c.fadeIn > 0 ? (local / c.fadeIn).clamp(0.0, 1.0) : 1.0,
      c.fadeOut > 0 ? ((c.duration - local) / c.fadeOut).clamp(0.0, 1.0) : 1.0,
    );
  }

  String _key(EditClip c) => '${c.isVideo ? 'v' : 'a'}:${c.id}:${c.path}';
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _serial(Future<void> Function() work) {
    final result = _queue.then((_) async {
      if (!_disposed) await work();
    });
    _queue = result.catchError((Object e) {
      error = e;
      _notify();
    });
    return result;
  }

  void setProject(EditProject project) {
    pause();
    error = null;
    _generation++;
    _project = project;
    _rangeStart = 0;
    _rangeEnd = project.videoDuration;
    _base = _base.clamp(0, _rangeEnd);
    currentVideo = null;
    _active.clear();
    _activeClips.clear();
    _audioCorrections.clear();
    // Drop replaced/deleted media without growing native decoder usage forever.
    unawaited(
      _serial(() async {
        final keys = _project.clips.map(_key).toSet();
        for (final key in _sources.keys.toList()) {
          if (!keys.contains(key)) await _sources.remove(key)!.dispose();
        }
      }),
    );
  }

  Future<void> _load(EditClip c) async {
    final key = _key(c);
    if (_sources.containsKey(key)) return;
    final source = _factory(c);
    try {
      await source.initialize();
    } catch (_) {
      await source.dispose();
      rethrow;
    }
    if (_disposed) {
      await source.dispose();
      return;
    }
    _sources[key] = source;
  }

  Future<void> seek(double seconds, {bool beforeBoundary = false}) {
    pause();
    final generation = _generation;
    return _serial(() async {
      if (generation != _generation) return;
      error = null;
      _base = seconds.clamp(_rangeStart, _rangeEnd);
      await _sync(forceSeek: true, beforeBoundary: beforeBoundary);
      _notify();
    });
  }

  /// A trim drag changes bounds, not media identity. Keep the visible decoder
  /// and frame attached until the new seek is ready instead of clearing the
  /// composition on each pointer update.
  Future<void> previewTrimEnd(EditProject project, double end) =>
      previewTimeline(project, end, beforeBoundary: true);

  Future<void> previewTimeline(
    EditProject project,
    double seconds, {
    bool beforeBoundary = false,
  }) {
    if (_playing) pause();
    final generation = _generation;
    return _serial(() async {
      if (generation != _generation) return;
      _project = project;
      _rangeEnd = project.videoDuration;
      _rangeStart = math.min(_rangeStart, _rangeEnd);
      _base = seconds.clamp(_rangeStart, _rangeEnd);
      error = null;
      await _sync(
        forceSeek: true,
        beforeBoundary: beforeBoundary,
        videoOnly: true,
      );
      _notify();
    });
  }

  Future<void> play() {
    final generation = _generation;
    final transport = _transport;
    return _serial(() async {
      if (generation != _generation) return;
      if (_base >= _rangeEnd - .02) _base = _rangeStart;
      error = null;
      // Only retain media in the selected handle range. Opening every video
      // eagerly consumes hardware decoders and stalls Media3 on mobile.
      final needed = _project.clips
          .where((c) => c.end > _rangeStart && c.start < _rangeEnd)
          .map(_key)
          .toSet();
      for (final key in _sources.keys.toList()) {
        if (!needed.contains(key)) {
          await _sources.remove(key)!.dispose();
          _active.remove(key);
          _activeClips.remove(key);
          _volumes.remove(key);
        }
      }
      if (_disposed || generation != _generation || transport != _transport) {
        return;
      }
      await _sync(forceSeek: true);
      if (_disposed || generation != _generation || transport != _transport) {
        return;
      }
      _playing = true;
      for (final key in _active) {
        _sources[key]!.play();
      }
      _clock.start();
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
      _notify();
    });
  }

  Future<void> pause() {
    _transport++;
    _base = position;
    _clock.stop();
    _clock.reset();
    _playing = false;
    _timer?.cancel();
    return _serial(() async {
      for (final source in _sources.values) {
        await source.pause();
      }
    });
  }

  void _tick() {
    if (_syncing || !_playing || _disposed) return;
    _syncing = true;
    unawaited(
      _serial(() async {
        try {
          // Media3 owns video time. Never chase a Dart stopwatch by seeking the
          // video every few frames; that restarts decoding and causes stutter.
          final masterClip = currentVideo;
          final master = masterClip == null ? null : _sources[_key(masterClip)];
          if (masterClip != null && master != null) {
            final native = await master.readPosition();
            if (!_playing || _disposed) return;
            // At EOF Media3 may report the final sample slightly before the
            // container duration. That frozen position must not remain the
            // master clock, or a longer soundtrack (and the stop button state)
            // can be stuck forever just before the video boundary.
            final ended = master.completed || native >= masterClip.outPoint;
            final timelineTime = ended
                ? masterClip.end
                : masterClip.start + native - masterClip.inPoint;
            _base = timelineTime.clamp(_rangeStart, _rangeEnd);
            _clock.reset();
            if (!ended && master.buffering) {
              _clock.stop();
            } else {
              _clock.start();
            }
          }
          if (position >= _rangeEnd) {
            unawaited(seek(_rangeEnd));
            _notify();
            return;
          }
          await _sync();
          _notify();
        } catch (e) {
          error = e;
          unawaited(pause());
          _notify();
        } finally {
          _syncing = false;
        }
      }),
    );
  }

  Future<void> _sync({
    bool forceSeek = false,
    bool beforeBoundary = false,
    bool videoOnly = false,
  }) async {
    final generation = _generation;
    // At the right handle show the last included frame, never the next clip.
    final time =
        (beforeBoundary || position >= _rangeEnd) && position > _rangeStart
        ? math.max(_rangeStart, position - .001)
        : position;
    final visibleVideo = _project.videoAt(time);
    final clips = _project.clips
        .where(
          (c) =>
              time >= c.start &&
              time < c.end &&
              (!c.isVideo || c.id == visibleVideo?.id) &&
              (!videoOnly || c.isVideo),
        )
        .toList();
    final keys = clips.map(_key).toSet();
    for (final key in _active.difference(keys)) {
      await _sources[key]?.pause();
    }
    // Keep only the visible video decoder. Hidden layers resume at their
    // timeline offset when uncovered, including duplicate source files.
    for (final key
        in _sources.keys
            .where((key) => key.startsWith('v:') && !keys.contains(key))
            .toList()) {
      await _sources.remove(key)!.dispose();
      _activeClips.remove(key);
      _volumes.remove(key);
    }
    final maxGain = clips.fold<double>(
      1,
      (gain, c) => math.max(gain, c.volume),
    );
    final masterClip = clips.where((c) => c.isVideo).firstOrNull;
    final videoStalled =
        masterClip != null && (_sources[_key(masterClip)]?.buffering ?? false);
    for (final c in clips) {
      await _load(c);
      if (_disposed || generation != _generation) return;
      final source = _sources[_key(c)]!;
      if (source.error != null) throw StateError('${source.error}');
      final offset = c.inPoint + time - c.start;
      final key = _key(c);
      final entering = _activeClips[key] != c.id;
      final now = DateTime.now().millisecondsSinceEpoch;
      final correctAudio =
          !c.isVideo &&
          _playing &&
          !videoStalled &&
          (source.position - offset).abs() > .3 &&
          now - (_audioCorrections[key] ?? 0) >= 1500;
      if (forceSeek || entering || correctAudio) {
        if (videoOnly && c.isVideo) {
          await duringUserVideoScrub(() => source.seek(offset));
        } else {
          await source.seek(offset);
        }
        _audioCorrections[key] = now;
      }
      final gain = c.hasAudio ? c.volume * fade(c, time) / maxGain : 0.0;
      if (entering ||
          _volumes[key] == null ||
          (_volumes[key]! - gain).abs() >= .005) {
        await source.volume(gain);
        _volumes[key] = gain;
      }
      if (_playing && !c.isVideo && videoStalled) {
        if (_audioStalled.add(key)) await source.pause();
      } else if (_playing &&
          (entering || forceSeek || _audioStalled.remove(key))) {
        source.play();
      }
    }
    if (_disposed || generation != _generation) return;
    _active
      ..clear()
      ..addAll(keys);
    _activeClips
      ..clear()
      ..addEntries(clips.map((c) => MapEntry(_key(c), c.id)));
    currentVideo = clips.where((c) => c.isVideo).firstOrNull;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _clock.stop();
    unawaited(
      _queue.then((_) async {
        for (final source in _sources.values) {
          await source.dispose();
        }
        _sources.clear();
      }),
    );
    super.dispose();
  }
}
