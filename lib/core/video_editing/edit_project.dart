import 'dart:math' as math;

/// Times are seconds. Source bounds and timeline placement are independent.
final class EditClip {
  const EditClip({
    required this.id,
    required this.path,
    required this.label,
    required this.sourceDuration,
    required this.outPoint,
    this.inPoint = 0,
    this.start = 0,
    this.track = 0,
    bool? isVideo,
    this.hasAudio = true,
    this.volume = 1,
    this.unmutedVolume = 1,
    this.fadeIn = 0,
    this.fadeOut = 0,
  }) : isVideo = isVideo ?? track == 0;
  final String id, path, label;
  final double sourceDuration,
      inPoint,
      outPoint,
      start,
      volume,
      unmutedVolume,
      fadeIn,
      fadeOut;
  // Track numbers define vertical order within each media type (lowest on top).
  final int track;
  final bool hasAudio;
  final bool isVideo;
  double get duration => outPoint - inPoint;
  double get end => start + duration;
  EditClip toggleMute() => copyWith(volume: volume > 0 ? 0 : unmutedVolume);
  EditClip copyWith({
    String? id,
    double? inPoint,
    double? outPoint,
    double? start,
    int? track,
    bool? isVideo,
    double? volume,
    double? unmutedVolume,
    double? fadeIn,
    double? fadeOut,
  }) => EditClip(
    id: id ?? this.id,
    path: path,
    label: label,
    sourceDuration: sourceDuration,
    inPoint: inPoint ?? this.inPoint,
    outPoint: outPoint ?? this.outPoint,
    start: start ?? this.start,
    track: track ?? this.track,
    isVideo: isVideo ?? this.isVideo,
    hasAudio: hasAudio,
    volume: volume ?? this.volume,
    unmutedVolume:
        unmutedVolume ??
        (volume != null && volume > 0
            ? volume
            : this.volume > 0
            ? this.volume
            : this.unmutedVolume),
    fadeIn: fadeIn ?? this.fadeIn,
    fadeOut: fadeOut ?? this.fadeOut,
  );
  Map<String, Object> toJson() => {
    'id': id,
    'path': path,
    'label': label,
    'sourceDuration': sourceDuration,
    'inPoint': inPoint,
    'outPoint': outPoint,
    'start': start,
    'track': track,
    'isVideo': isVideo,
    'hasAudio': hasAudio,
    'volume': volume,
    'unmutedVolume': unmutedVolume,
    'fadeIn': fadeIn,
    'fadeOut': fadeOut,
  };
  factory EditClip.fromJson(Map<String, dynamic> j) => EditClip(
    id: j['id'] as String,
    path: j['path'] as String,
    label: j['label'] as String,
    sourceDuration: (j['sourceDuration'] as num).toDouble(),
    inPoint: (j['inPoint'] as num).toDouble(),
    outPoint: (j['outPoint'] as num).toDouble(),
    start: (j['start'] as num).toDouble(),
    track: j['track'] as int,
    isVideo: j['isVideo'] as bool?,
    hasAudio: j['hasAudio'] as bool,
    volume: (j['volume'] as num).toDouble(),
    unmutedVolume: (j['unmutedVolume'] as num?)?.toDouble() ?? 1,
    fadeIn: (j['fadeIn'] as num).toDouble(),
    fadeOut: (j['fadeOut'] as num).toDouble(),
  );
}

final class EditProject {
  EditProject(Iterable<EditClip> clips) : clips = List.unmodifiable(clips) {
    final ids = <String>{};
    for (final c in this.clips) {
      if (!ids.add(c.id) ||
          ![
            c.sourceDuration,
            c.inPoint,
            c.outPoint,
            c.start,
            c.volume,
            c.unmutedVolume,
            c.fadeIn,
            c.fadeOut,
          ].every((v) => v.isFinite) ||
          (c.isVideo && c.start < 0) ||
          c.inPoint < 0 ||
          c.duration < .04 ||
          c.outPoint > c.sourceDuration + .001 ||
          c.track < 0 ||
          c.volume < 0 ||
          c.unmutedVolume <= 0 ||
          c.unmutedVolume > 2 ||
          c.volume > 2 ||
          c.fadeIn < 0 ||
          c.fadeOut < 0 ||
          c.fadeIn + c.fadeOut > c.duration + .001) {
        throw const FormatException('片段時間或音量無效');
      }
      for (final other in this.clips) {
        if (other.track == c.track && other.isVideo != c.isVideo) {
          throw const FormatException(
            'A track cannot mix video and audio clips',
          );
        }
        if (other.id != c.id &&
            other.track == c.track &&
            c.start < other.end - .001 &&
            c.end > other.start + .001) {
          throw const FormatException('同一軌的片段不能重疊，請移動到空白位置');
        }
      }
    }
  }
  final List<EditClip> clips;
  double get duration => clips.fold(0, (v, c) => math.max(v, c.end));

  /// The video track defines the playable/exportable composition. Audio may
  /// extend outside it for non-destructive positioning, but cannot lengthen it.
  double get videoDuration => clips
      .where((c) => c.isVideo)
      .fold<double>(0, (v, c) => math.max(v, c.end));
  int get nextAudioTrack => clips.fold(0, (v, c) => math.max(v, c.track)) + 1;
  int get nextVideoTrack => clips.isEmpty ? 0 : nextAudioTrack;
  List<int> tracks({required bool video}) =>
      clips
          .where((c) => c.isVideo == video)
          .map((c) => c.track)
          .toSet()
          .toList()
        ..sort();

  EditClip? videoAt(double time) {
    final active =
        clips
            .where((c) => c.isVideo && c.start <= time && time < c.end)
            .toList()
          ..sort((a, b) => a.track.compareTo(b.track));
    return active.firstOrNull;
  }

  /// Swap whole tracks, including split clips and their linked original audio.
  EditProject reorderTrack(int track, {required bool up}) {
    final clip = clips.firstWhere((c) => c.track == track);
    final order = tracks(video: clip.isVideo);
    final index = order.indexOf(track);
    final target = index + (up ? -1 : 1);
    if (target < 0 || target >= order.length) return this;
    final other = order[target];
    return EditProject([
      for (final c in clips)
        c.track == track
            ? c.copyWith(track: other)
            : c.track == other
            ? c.copyWith(track: track)
            : c,
    ]);
  }

  /// Only a bounded gap before a later clip can be closed. A trailing blank
  /// area has no following clip to move. Leading gaps begin at timeline zero.
  ({double start, double end})? gapAt(int track, double time) {
    if (time < 0 || !time.isFinite) return null;
    return gapsOnTrack(
      track,
    ).where((gap) => time >= gap.start && time < gap.end).firstOrNull;
  }

  List<({double start, double end})> gapsOnTrack(int track) {
    final ordered = clips.where((c) => c.track == track).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final gaps = <({double start, double end})>[];
    var previousEnd = 0.0;
    for (final c in ordered) {
      if (c.start > previousEnd) gaps.add((start: previousEnd, end: c.start));
      previousEnd = math.max(previousEnd, c.end);
    }
    return gaps;
  }

  EditProject removeGap(int track, double time) {
    final gap = gapAt(track, time);
    if (gap == null) return this;
    return EditProject([
      for (final c in clips)
        c.track == track && c.start >= gap.end
            ? c.copyWith(start: c.start - (gap.end - gap.start))
            : c,
    ]);
  }

  EditProject add(EditClip c) => EditProject([...clips, c]);

  /// Drag an edge without shifting the opposite edge or neighboring clips.
  EditClip trimEdge(
    EditClip clip, {
    required bool left,
    required double delta,
  }) {
    final others = clips.where((c) => c.id != clip.id && c.track == clip.track);
    final previousEnd = others
        .where((c) => c.end <= clip.start + .001)
        .fold<double>(
          clip.isVideo ? 0 : double.negativeInfinity,
          (end, c) => math.max(end, c.end),
        );
    final nextStart = others
        .where((c) => c.start >= clip.end - .001)
        .fold<double>(double.infinity, (start, c) => math.min(start, c.start));
    final minimum = math.min(.05, clip.duration);
    final change = left
        ? delta.clamp(
            math.max(-clip.inPoint, previousEnd - clip.start),
            clip.duration - minimum,
          )
        : delta.clamp(
            minimum - clip.duration,
            math.min(clip.sourceDuration - clip.outPoint, nextStart - clip.end),
          );
    final duration = clip.duration + (left ? -change : change);
    final fadeTotal = clip.fadeIn + clip.fadeOut;
    final fadeScale = fadeTotal > duration ? duration / fadeTotal : 1.0;
    return clip.copyWith(
      start: left ? clip.start + change : clip.start,
      inPoint: left ? clip.inPoint + change : clip.inPoint,
      outPoint: left ? clip.outPoint : clip.outPoint + change,
      fadeIn: clip.fadeIn * fadeScale,
      fadeOut: clip.fadeOut * fadeScale,
    );
  }

  EditProject update(EditClip c) =>
      EditProject([for (final old in clips) old.id == c.id ? c : old]);
  EditProject delete(String id) => EditProject(clips.where((c) => c.id != id));
  EditProject split(String id, double time, String newId) {
    final c = clips.firstWhere((c) => c.id == id);
    final offset = time - c.start;
    if (offset < .04 || c.duration - offset < .04) {
      throw const FormatException('請將播放游標移到片段內部再分割');
    }
    return EditProject([
      for (final old in clips)
        if (old.id != id)
          old
        else ...[
          c.copyWith(
            outPoint: c.inPoint + offset,
            fadeIn: math.min(c.fadeIn, offset),
            fadeOut: 0,
          ),
          c.copyWith(
            id: newId,
            start: time,
            inPoint: c.inPoint + offset,
            fadeIn: 0,
            fadeOut: math.min(c.fadeOut, c.duration - offset),
          ),
        ],
    ]);
  }

  EditProject replace(String id, EditClip replacement) {
    final old = clips.firstWhere((c) => c.id == id);
    final extra = math.max(0.0, replacement.duration - old.duration);
    return EditProject([
      for (final c in clips)
        if (c.id == id)
          replacement.copyWith(
            id: id,
            start: old.start,
            track: old.track,
            isVideo: old.isVideo,
            volume: old.volume,
            unmutedVolume: old.volume > 0 ? old.volume : old.unmutedVolume,
          )
        else if (c.track == old.track && c.start >= old.end - .001)
          c.copyWith(start: c.start + extra)
        else
          c,
    ]);
  }

  Map<String, Object> toJson() => {
    'version': 1,
    'clips': clips.map((c) => c.toJson()).toList(),
  };
  factory EditProject.fromJson(Map<String, dynamic> j) {
    if (j['version'] != 1) throw const FormatException('不支援的剪輯專案版本');
    return EditProject(
      (j['clips'] as List).map(
        (c) => EditClip.fromJson(c as Map<String, dynamic>),
      ),
    );
  }
}

final class EditHistory {
  EditProject project = EditProject([]);
  final _undo = <EditProject>[], _redo = <EditProject>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  void reset(EditProject next) {
    project = next;
    _undo.clear();
    _redo.clear();
  }

  void commit(EditProject next) {
    _undo.add(project);
    if (_undo.length > 80) _undo.removeAt(0);
    _redo.clear();
    project = next;
  }

  void undo() {
    if (canUndo) {
      _redo.add(project);
      project = _undo.removeLast();
    }
  }

  void redo() {
    if (canRedo) {
      _undo.add(project);
      project = _redo.removeLast();
    }
  }
}
