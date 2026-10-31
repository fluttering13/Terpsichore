import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../widgets/alignment_results_sheet.dart';
import '../widgets/saved_project_controls.dart';
import '../localization/app_text.dart';
import '../../../core/saved_projects/saved_project.dart';
import '../../../core/shared_video_playback/video_source.dart';
import '../../../core/video_conversion/video_conversion.dart';
import '../../../core/video_editing/edit_project.dart';
import '../../../core/video_editing/alignment_placement.dart';
import '../../../core/video_editing/music_alignment.dart';
import '../../../infrastructure/video_editing/edit_media_service.dart';
import '../../../infrastructure/video_editing/edit_live_preview.dart';
import '../../../infrastructure/video_playback/local_video_controller.dart';

final class VideoEditorScreen extends StatefulWidget {
  const VideoEditorScreen({
    this.active = true,
    this.mediaService,
    this.livePreview,
    super.key,
  });
  final bool active;
  final EditMediaService? mediaService;
  final EditLivePreview? livePreview;
  @override
  State<VideoEditorScreen> createState() => _VideoEditorScreenState();
}

final class _VideoEditorScreenState extends State<VideoEditorScreen>
    with WidgetsBindingObserver {
  final _history = EditHistory();
  late final _media = widget.mediaService ?? EditMediaService();
  Future<void> _saveQueue = Future.value();
  late final _live = widget.livePreview ?? EditLivePreview();
  VideoPlayerController? get _player => _live.video;
  String? _selected, _error, _output;
  String? _videoRangeId;
  String? _savedProjectId, _savedProjectName;
  bool _busy = true;
  bool _scrubbing = false;
  String _status = '';
  double _progress = 0, _position = 0, _zoom = 1, _timelineSpan = 1;
  bool _resumeAfterScrub = false;
  EditClip? _edgePreview, _edgeOriginal;
  ({EditProject project, double position, bool beforeBoundary})?
  _pendingTrimPreview;
  bool _trimPreviewRunning = false;
  Timer? _trimPreviewTimer;
  EditClip? _moveOriginal;
  double _movePointerStart = 0, _moveScale = 1;
  double _edgePointerStart = 0;
  VideoOutputFormat _format = VideoOutputFormat.mp4;
  VideoCodec _codec = VideoCodec.h264;
  VideoQuality _quality = VideoQuality.balanced;
  VideoResolution _resolution = VideoResolution.p1080;
  int _fps = 30;
  EditProject get _project => _history.project;
  EditClip? get _clip =>
      _edgePreview ??
      _project.clips.where((c) => c.id == _selected).firstOrNull;
  String t(String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'en' ? en : zh;
  String errorText(Object error) => formatAppError(
    error,
    english: Localizations.localeOf(context).languageCode == 'en',
  );
  String time(double seconds) =>
      '${seconds < 0 ? '-' : ''}${(seconds.abs() ~/ 60).toString().padLeft(2, '0')}:${(seconds.abs() % 60).toStringAsFixed(2).padLeft(5, '0')}';
  String id() => DateTime.now().microsecondsSinceEpoch.toString();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _live.addListener(_tick);
    _restore();
  }

  Future<void> _restore() async {
    try {
      final saved = await _media.load();
      if (mounted && saved != null) {
        setState(() => _history.project = saved);
        _live.setProject(saved);
        _timelineSpan = math.max(1, saved.duration);
        _selectPlaybackRange();
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didUpdateWidget(covariant VideoEditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _live.pause();
    if (widget.active && !oldWidget.active) {
      _zoom = 1;
      _timelineSpan = math.max(1, _project.duration);
      _selectPlaybackRange();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _live.pause();
  }

  @override
  void dispose() {
    _trimPreviewTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _media.cancel();
    _live.removeListener(_tick);
    _live.dispose();
    super.dispose();
  }

  void _tick() {
    if (mounted) {
      setState(() {
        if (!_scrubbing) _position = _live.position;
        if (_live.error != null) _error = '${_live.error}';
      });
    }
  }

  void _changed({bool refreshPreview = true}) {
    final hadPreview = _player != null;
    _live.setProject(_project);
    _timelineSpan = _project.clips.isEmpty
        ? 1
        : math.max(_timelineSpan, _project.duration);
    _output = null;
    _edgePreview = null;
    _selectPlaybackRange();
    if (refreshPreview && hadPreview && !_scrubbing) {
      scheduleMicrotask(() {
        if (mounted) unawaited(_seek(_position));
      });
    }
    final snapshot = _project;
    _saveQueue = _saveQueue.then((_) => _media.save(snapshot)).catchError((
      Object e,
    ) {
      if (mounted) setState(() => _error = '草稿儲存失敗 / Draft save failed: $e');
    });
  }

  void _selectPlaybackRange({String? id}) {
    if (id != null) _selected = id;
    if (!_project.clips.any((c) => c.id == _selected)) {
      final ordered = _project.clips.toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      _selected =
          (ordered.where((c) => c.isVideo).firstOrNull ?? ordered.firstOrNull)
              ?.id;
    }
    final clip = _project.clips.where((c) => c.id == _selected).firstOrNull;
    if (clip?.isVideo == true) _videoRangeId = clip!.id;
    final reference = _project.clips
        .where((c) => c.isVideo && c.id == _videoRangeId)
        .firstOrNull;
    final layered = _project.clips.where((c) => c.isVideo).length > 1;
    _live.setPlaybackRange(
      layered ? 0 : reference?.start ?? 0,
      layered
          ? _project.videoDuration
          : reference?.end ?? _project.videoDuration,
    );
    _position = _position.clamp(_live.rangeStart, _live.rangeEnd);
  }

  void _commit(EditProject Function() edit) {
    try {
      setState(() {
        _history.commit(edit());
        _changed();
        _error = null;
      });
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  Future<void> _work(String status, Future<void> Function() action) async {
    if (_busy) return;
    await _live.pause();
    if (!mounted) return;
    _media.begin();
    setState(() {
      _busy = true;
      _status = status;
      _progress = 0;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
        });
      }
    }
  }

  Future<void> _pick(bool video, {EditClip? replace}) async {
    if (_busy) return;
    await _live.pause();
    if (!mounted) return;
    final source = await showModalBottomSheet<EditImportSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(t('從相簿選影片', 'Choose video from gallery')),
              subtitle: video
                  ? null
                  : Text(t('只匯入影片中的音軌', 'Import only the audio track')),
              onTap: () => Navigator.pop(context, EditImportSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: Text(t('從檔案選擇', 'Choose from files')),
              subtitle: Text(
                video
                    ? t('選擇影片檔案', 'Choose a video file')
                    : t('選擇音檔或影片', 'Choose an audio or video file'),
              ),
              onTap: () => Navigator.pop(context, EditImportSource.files),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    await _work(t('正在匯入素材…', 'Importing media…'), () async {
      final c = await _media.pick(
        video: video,
        source: source,
        track:
            replace?.track ??
            (video ? _project.nextVideoTrack : _project.nextAudioTrack),
      );
      if (c == null || !mounted) return;
      final added = c.copyWith(start: video ? _project.videoDuration : 0);
      _commit(
        () => replace == null
            ? _project.add(added)
            : _project.replace(replace.id, c),
      );
      setState(() => _selectPlaybackRange(id: replace?.id ?? c.id));
      if (_project.clips.length == 1 &&
          video &&
          added.start == 0 &&
          replace == null) {
        await _live.seek(_live.rangeStart);
      }
    });
  }

  void _onProgress(double p) {
    if (mounted) setState(() => _progress = p);
  }

  Future<void> _preview() async {
    if (_live.playing) {
      await _live.pause();
      if (mounted) setState(() {});
      return;
    }
    await _work(t('正在開啟即時預覽…', 'Opening live preview…'), () async {
      await _live.seek(_live.rangeStart);
      if (mounted && widget.active) await _live.play();
    });
  }

  Future<void> _seek(double value) async {
    _trimPreviewTimer?.cancel();
    _trimPreviewTimer = null;
    _pendingTrimPreview = null;
    setState(() {
      _position = value.clamp(_live.rangeStart, _live.rangeEnd);
      _scrubbing = false;
    });
    try {
      await _live.seek(_position);
      if (_resumeAfterScrub &&
          mounted &&
          widget.active &&
          _position < _live.rangeEnd) {
        await _live.play();
      }
      _resumeAfterScrub = false;
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _beginTimelineScrub() {
    _scrubbing = true;
    _resumeAfterScrub = _live.playing;
    _live.pause();
  }

  void _scrubTimelineTo(double value) {
    setState(() => _position = value.clamp(_live.rangeStart, _live.rangeEnd));
    _queueTimelinePreview(_project, _position);
  }

  // Coalesce drag updates while Media3 is seeking; don't queue every pointer
  // event and keep playing stale frames after the handle has moved on.
  void _previewTrimEnd(EditClip clip) {
    _queueTimelinePreview(
      _project.update(clip),
      clip.end,
      beforeBoundary: true,
    );
  }

  void _queueTimelinePreview(
    EditProject project,
    double position, {
    bool beforeBoundary = false,
  }) {
    _pendingTrimPreview = (
      project: project,
      position: position,
      beforeBoundary: beforeBoundary,
    );
    if (_trimPreviewRunning || _trimPreviewTimer != null) return;
    // Coalesce within a display-frame interval; Media3 scrubbing mode handles
    // decoder optimization instead of limiting previews to 20 fps in Dart.
    _trimPreviewTimer = Timer(const Duration(milliseconds: 16), () {
      _trimPreviewTimer = null;
      unawaited(_flushTrimPreview());
    });
  }

  Future<void> _flushTrimPreview() async {
    if (!mounted || _pendingTrimPreview == null) return;
    _trimPreviewRunning = true;
    final next = _pendingTrimPreview!;
    _pendingTrimPreview = null;
    try {
      await _live.previewTimeline(
        next.project,
        next.position,
        beforeBoundary: next.beforeBoundary,
      );
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      _trimPreviewRunning = false;
      if (mounted && _pendingTrimPreview != null) {
        final pending = _pendingTrimPreview!;
        _queueTimelinePreview(
          pending.project,
          pending.position,
          beforeBoundary: pending.beforeBoundary,
        );
      }
    }
  }

  Future<void> _saveProject({bool saveAs = false}) async {
    if (_busy || _project.clips.isEmpty) return;
    await _live.pause();
    if (!mounted) return;
    var name = _savedProjectName;
    if (_savedProjectId == null || saveAs) {
      name = await requestProjectName(
        context,
        initialValue: _savedProjectName ?? _project.clips.first.label,
        title: '儲存影片剪輯專案',
      );
    }
    if (name == null || !mounted) return;
    await _work(t('正在儲存專案…', 'Saving project…'), () async {
      final saved = await _media.saveNamedProject(
        id: saveAs ? null : _savedProjectId,
        name: name!,
        project: _project,
        settings: {
          'format': _format.name,
          'codec': _codec.name,
          'quality': _quality.name,
          'resolution': _resolution.name,
          'fps': _fps,
          'position': _position,
          'selectedClipId': _selected,
        },
      );
      if (!mounted) return;
      setState(() {
        _savedProjectId = saved.id;
        _savedProjectName = saved.name;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t('已儲存「${saved.name}」', 'Saved “${saved.name}”')),
        ),
      );
    });
  }

  Future<void> _loadProject(SavedProject saved) async {
    if (_busy) return;
    await _work(t('正在開啟專案…', 'Opening project…'), () async {
      if (saved.mode != SavedProjectMode.videoEditing) {
        throw const FormatException('Invalid project type');
      }
      final data = saved.data;
      final restored = EditProject.fromJson(
        Map<String, dynamic>.from(data['project'] as Map),
      );
      await _media.validateProjectMedia(restored);
      final format =
          VideoOutputFormat.values
              .where((v) => v.name == data['format'])
              .firstOrNull ??
          VideoOutputFormat.mp4;
      final codec =
          format.supportedCodecs
              .where((v) => v.name == data['codec'])
              .firstOrNull ??
          format.supportedCodecs.first;
      final quality =
          VideoQuality.values
              .where((v) => v.name == data['quality'])
              .firstOrNull ??
          VideoQuality.balanced;
      final resolution =
          VideoResolution.values
              .where((v) => v.name == data['resolution'])
              .firstOrNull ??
          VideoResolution.p1080;
      if (!mounted) return;
      _trimPreviewTimer?.cancel();
      _trimPreviewTimer = null;
      _pendingTrimPreview = null;
      setState(() {
        _scrubbing = false;
        _resumeAfterScrub = false;
        _edgeOriginal = null;
        _moveOriginal = null;
        _history.reset(restored);
        _savedProjectId = saved.id;
        _savedProjectName = saved.name;
        _selected = data['selectedClipId'] as String?;
        _videoRangeId = null;
        _format = format;
        _codec = codec;
        _quality = quality;
        _resolution = resolution;
        _fps = [24, 25, 30, 60].contains(data['fps']) ? data['fps'] as int : 30;
        final position = (data['position'] as num?)?.toDouble() ?? 0;
        _position = position.isFinite ? position : 0;
        _zoom = 1;
        _timelineSpan = math.max(1, restored.duration);
        _changed(refreshPreview: false);
      });
      await _saveQueue;
      if (restored.clips.any((c) => c.isVideo)) await _live.seek(_position);
    });
  }

  Future<void> _properties(EditClip c, {bool effects = false}) async {
    final values = effects
        ? [c.fadeIn, c.fadeOut]
        : [c.inPoint, c.outPoint, c.volume];
    final fields = [
      for (final v in values) TextEditingController(text: v.toStringAsFixed(3)),
    ];
    final labels = effects
        ? [t('淡入（秒）', 'Fade in (s)'), t('淡出（秒）', 'Fade out (s)')]
        : [
            t('起始時間（秒）', 'Start time (s)'),
            t('結束時間（秒）', 'End time (s)'),
            t('音量（0–2，0 為靜音）', 'Volume (0–2, 0 mutes)'),
          ];
    String? error;
    final result = await showDialog<EditClip>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            effects
                ? t('轉場：淡入／淡出', 'Transition: fade in / out')
                : t('片段時間與音量', 'Clip timing and volume'),
          ),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(c.label),
                  for (var i = 0; i < fields.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: TextField(
                        controller: fields[i],
                        decoration: InputDecoration(labelText: labels[i]),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ),
                    ),
                  if (error != null)
                    Text(
                      errorText(error!),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final v = fields.map((f) => double.parse(f.text)).toList();
                  final duration = effects ? c.duration : v[1] - v[0];
                  final fadeTotal = c.fadeIn + c.fadeOut;
                  final fadeScale = duration > 0 && fadeTotal > duration
                      ? duration / fadeTotal
                      : 1.0;
                  final updated = effects
                      ? c.copyWith(fadeIn: v[0], fadeOut: v[1])
                      : c.copyWith(
                          inPoint: v[0],
                          outPoint: v[1],
                          volume: v[2],
                          fadeIn: c.fadeIn * fadeScale,
                          fadeOut: c.fadeOut * fadeScale,
                        );
                  _project.update(updated); // Validate before closing.
                  Navigator.pop(context, updated);
                } catch (e) {
                  update(() => error = '$e');
                }
              },
              child: Text(t('套用', 'Apply')),
            ),
          ],
        ),
      ),
    );
    // Dialog routes animate out before their TextFields are disposed.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    for (final field in fields) {
      field.dispose();
    }
    if (result != null && mounted) _commit(() => _project.update(result));
  }

  Future<void> _menu(EditClip c, {bool audioTrack = false}) async {
    setState(() {
      _selectPlaybackRange(id: c.id);
      _edgePreview = null;
    });
    final tracks = _project.tracks(video: c.isVideo);
    final trackIndex = tracks.indexOf(c.track);
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(c.label),
                subtitle: Text(
                  '${t(c.isVideo ? '影片軌' : '音樂軌', c.isVideo ? 'Video track' : 'Audio track')} ${trackIndex + 1} · ${time(c.start)} – ${time(c.end)}',
                ),
              ),
              for (final item in [
                ('move', Icons.open_with, t('移動／精確裁切', 'Move / precise trim')),
                if (trackIndex > 0)
                  ('up', Icons.arrow_upward, t('軌道上移', 'Move track up')),
                if (trackIndex < tracks.length - 1)
                  ('down', Icons.arrow_downward, t('軌道下移', 'Move track down')),
                if (c.hasAudio && (!c.isVideo || audioTrack))
                  (
                    'mute',
                    c.volume > 0 ? Icons.volume_off : Icons.volume_up,
                    c.volume > 0 ? t('靜音', 'Mute') : t('取消靜音', 'Unmute'),
                  ),
                ('replace', Icons.swap_horiz, t('置換', 'Replace')),
                ('split', Icons.content_cut, t('在游標處分割', 'Split at playhead')),
                (
                  'delete',
                  Icons.delete_outline,
                  t('刪除（保留空隙）', 'Delete (keep gap)'),
                ),
                ('fade', Icons.gradient, t('轉場／淡入淡出', 'Transition / fades')),
                if (!c.isVideo)
                  ('align', Icons.auto_fix_high, t('自動對齊音樂', 'Align music')),
              ])
                ListTile(
                  leading: Icon(item.$2),
                  title: Text(item.$3),
                  onTap: () => Navigator.pop(context, item.$1),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'up':
        _commit(() => _project.reorderTrack(c.track, up: true));
      case 'down':
        _commit(() => _project.reorderTrack(c.track, up: false));
      case 'mute':
        _commit(() => _project.update(c.toggleMute()));
      case 'move':
        await _properties(c);
      case 'replace':
        await _pick(c.isVideo, replace: c);
      case 'split':
        _commit(() => _project.split(c.id, _position, id()));
      case 'delete':
        _commit(() => _project.delete(c.id));
      case 'fade':
        await _properties(c, effects: true);
      case 'align':
        await _align(c);
    }
  }

  Future<void> _align(EditClip audio) async {
    final videos = _project.clips
        .where((c) => c.isVideo && c.hasAudio)
        .toList();
    if (videos.isEmpty) {
      setState(
        () => _error = t('請先加入有原聲的影片', 'Add a video with original audio first'),
      );
      return;
    }
    final video = videos.length == 1
        ? videos.first
        : await showDialog<EditClip>(
            context: context,
            builder: (context) => SimpleDialog(
              title: Text(t('選擇要比對的影片片段', 'Choose reference video clip')),
              children: [
                for (final c in videos)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, c),
                    child: Text(
                      '${c.label} · ${time(c.start)} – ${time(c.end)}',
                    ),
                  ),
              ],
            ),
          );
    if (video == null || !mounted) return;
    List<MusicMatch> matches = [];
    await _work(t('正在比對音樂特徵…', 'Matching musical features…'), () async {
      matches = await _media.align(video, audio);
    });
    if (!mounted || _error != null) return;
    if (matches.isEmpty) {
      setState(
        () => _error = t(
          '沒有可靠候選。請選至少 5 秒、音樂較清楚的片段再試。',
          'No reliable candidates. Try at least 5 seconds with clearer music.',
        ),
      );
      return;
    }
    final selection = await showModalBottomSheet<AlignmentSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (dialogContext) => AlignmentResultsSheet(
        project: _project,
        video: video,
        audio: audio,
        matches: matches,
        onAudition: (m) =>
            _audition(video, audio, m, isOpen: () => dialogContext.mounted),
        onApply: (choice) => Navigator.pop(dialogContext, choice),
      ),
    );
    if (selection != null && mounted) {
      _applyMatch(video, audio, selection.match, selection.muteOriginal);
    }
  }

  void _applyMatch(EditClip video, EditClip audio, MusicMatch m, bool mute) {
    _videoRangeId = video.id;
    final aligned = alignedAudioClip(_project, video, audio, m);
    _commit(() {
      var next = _project.update(aligned);
      if (mute) next = next.update(video.copyWith(volume: 0));
      return next;
    });
    setState(() {
      _selectPlaybackRange(id: aligned.id);
      _position = (video.start + m.videoOffset).clamp(
        _live.rangeStart,
        _live.rangeEnd,
      );
    });
  }

  Future<bool?> _audition(
    EditClip video,
    EditClip audio,
    MusicMatch m, {
    bool Function()? isOpen,
  }) async {
    String? path;
    await _work(t('正在準備 8 秒對齊試聽…', 'Preparing 8-second audition…'), () async {
      final length = math.min(
        8.0,
        math.min(
          video.duration - m.videoOffset,
          audio.duration - m.audioOffset,
        ),
      );
      final trial = EditProject([
        video.copyWith(
          start: 0,
          inPoint: video.inPoint + m.videoOffset,
          outPoint: video.inPoint + m.videoOffset + length,
          fadeIn: 0,
          fadeOut: 0,
          volume: .5,
        ),
        audio.copyWith(
          start: 0,
          track: 1,
          inPoint: audio.inPoint + m.audioOffset,
          outPoint: audio.inPoint + m.audioOffset + length,
          fadeIn: 0,
          fadeOut: 0,
          volume: .5,
        ),
      ]);
      path = await _media.render(trial, preview: true, progress: _onProgress);
    });
    if (path == null) return null;
    if (!mounted || isOpen?.call() == false) {
      if (await File(path!).exists()) await File(path!).delete();
      return null;
    }
    final controller = createLocalVideoController(
      VideoSource(id: path!, path: path!, label: 'Audition'),
    );
    try {
      await controller.initialize();
      if (!mounted || isOpen?.call() == false) return null;
      await controller.setLooping(true);
      await controller.play();
      if (!mounted || isOpen?.call() == false) return null;
      final apply = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            t(
              '原聲與配樂各半音量試聽',
              'Audition: original and soundtrack at half volume',
            ),
          ),
          content: SizedBox(
            width: 420,
            child: AspectRatio(
              aspectRatio: controller.value.aspectRatio,
              child: VideoPlayer(controller),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('返回候選', 'Back to candidates')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('使用這個位置', 'Use this position')),
            ),
          ],
        ),
      );
      return apply ?? false;
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return null;
    } finally {
      await controller.dispose();
      if (await File(path!).exists()) await File(path!).delete();
    }
  }

  Future<void> _export() =>
      _work(t('正在匯出作品…', 'Exporting composition…'), () async {
        final path = await _media.render(
          _project,
          format: _format,
          codec: _codec,
          quality: _quality,
          resolution: _resolution,
          fps: _fps,
          progress: _onProgress,
        );
        if (mounted) setState(() => _output = path);
      });
  Future<void> _share() async {
    final box = context.findRenderObject() as RenderBox?;
    await _work(t('正在開啟分享…', 'Opening share…'), () async {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(_output!, mimeType: _format.mimeType)],
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    });
  }

  Future<void> _exportPanel() async {
    await _live.pause();
    if (!mounted) return;
    final export = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t('匯出作品', 'Export composition'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                t(
                  '選擇格式與畫質，專案仍可繼續編輯。',
                  'Choose a format and quality. Your project remains editable.',
                ),
              ),
              const SizedBox(height: 20),
              _exportOptions(update),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.file_upload_outlined),
                label: Text(t('匯出完整作品', 'Export composition')),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (export == true) await _export();
  }

  void _projectAction(String action) {
    if (action == 'new') {
      _savedProjectId = null;
      _savedProjectName = null;
      _commit(() => EditProject([]));
    } else if (action == 'copy') {
      unawaited(_saveProject(saveAs: true));
    } else if (action == 'help') {
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('時間軸操作', 'Timeline controls'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 16),
                Text(
                  t(
                    '拖曳時間尺預覽畫面。\n拖曳黃色把手裁切，拖曳片段中間移動。\n長按片段開啟操作選單。\n長按空白處可移除空隙。\n影片重疊時，最上層優先。',
                    'Drag the ruler to preview.\nDrag yellow handles to trim, or the middle to move.\nLong press a clip for actions.\nLong press a gap to remove it.\nThe top video layer takes priority.',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
  }

  Widget _projectHeader(bool videoExists) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t('影片剪輯', 'Video editor'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                _savedProjectName == null
                    ? t('草稿自動儲存', 'Draft autosaved')
                    : '${t('專案', 'Project')}：$_savedProjectName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        SavedProjectControls(
          mode: SavedProjectMode.videoEditing,
          enabled: !_busy,
          canSave: _project.clips.isNotEmpty,
          onSave: _saveProject,
          onLoad: _loadProject,
        ),
        IconButton.filledTonal(
          tooltip: t('匯出設定', 'Export settings'),
          onPressed: !_busy && videoExists ? _exportPanel : null,
          icon: const Icon(Icons.file_upload_outlined),
        ),
        PopupMenuButton<String>(
          tooltip: t('專案選單', 'Project options'),
          enabled: !_busy,
          onSelected: _projectAction,
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'new',
              enabled: _project.clips.isNotEmpty,
              child: Text(t('新建草稿', 'New draft')),
            ),
            if (_savedProjectId != null)
              PopupMenuItem(
                value: 'copy',
                child: Text(t('另存新專案', 'Save as new project')),
              ),
            PopupMenuItem(value: 'help', child: Text(t('操作說明', 'How to edit'))),
          ],
        ),
      ],
    ),
  );

  Widget _previewArea(bool videoExists) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: AspectRatio(
        key: const ValueKey('editor-preview-viewport'),
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: Colors.black,
          child: videoExists && _player?.value.isInitialized == true
              ? Center(
                  child: AspectRatio(
                    aspectRatio: _player!.value.aspectRatio,
                    child: Opacity(
                      opacity: _live.videoOpacity,
                      child: VideoPlayer(_player!),
                    ),
                  ),
                )
              : Center(
                  child: Text(
                    videoExists
                        ? ''
                        : t('加入影片開始剪輯', 'Add a video to start editing'),
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
        ),
      ),
    ),
  );

  Widget _transport(bool videoExists) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Column(
      children: [
        Row(
          children: [
            IconButton.filled(
              tooltip: t('播放／暫停', 'Play / pause'),
              onPressed:
                  !_busy && videoExists && _live.rangeEnd > _live.rangeStart
                  ? _preview
                  : null,
              icon: Icon(_live.playing ? Icons.pause : Icons.play_arrow),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${time(_position)} / ${time(_project.videoDuration)}',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: t('復原', 'Undo'),
              icon: const Icon(Icons.undo),
              onPressed: !_busy && _history.canUndo
                  ? () => setState(() {
                      _history.undo();
                      _changed();
                    })
                  : null,
            ),
            IconButton(
              tooltip: t('重做', 'Redo'),
              icon: const Icon(Icons.redo),
              onPressed: !_busy && _history.canRedo
                  ? () => setState(() {
                      _history.redo();
                      _changed();
                    })
                  : null,
            ),
          ],
        ),
        SizedBox(
          height: 32,
          child: Slider(
            key: const ValueKey('playback-position'),
            value: _position.clamp(0, math.max(.01, _project.videoDuration)),
            max: math.max(.01, _project.videoDuration),
            onChangeStart: _busy ? null : (_) => _beginTimelineScrub(),
            onChanged: _busy ? null : _scrubTimelineTo,
            onChangeEnd: _busy ? null : _seek,
          ),
        ),
      ],
    ),
  );

  Widget _selectedClipCard(EditClip clip) => Card(
    margin: const EdgeInsets.only(top: 12),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('選取片段', 'Selected clip'),
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 4),
          Text(
            clip.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            '${time(clip.inPoint)} → ${time(clip.outPoint)}  ·  ${t('長度', 'Duration')} ${time(clip.duration)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton(
                onPressed: _busy ? null : () => _properties(clip),
                child: Text(t('精確時間／音量', 'Timing / volume')),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _menu(clip),
                child: Text(t('片段操作', 'Clip actions')),
              ),
              if (!clip.isVideo)
                FilledButton.icon(
                  onPressed: _busy ? null : () => _align(clip),
                  icon: const Icon(Icons.auto_fix_high),
                  label: Text(t('自動對齊', 'Auto align')),
                ),
            ],
          ),
        ],
      ),
    ),
  );

  List<Widget> _editingContent() => [
    if (_busy) ...[
      LinearProgressIndicator(value: _progress > 0 ? _progress : null),
      Row(
        children: [
          Expanded(child: Text(_status)),
          TextButton(
            onPressed: () {
              _live.pause();
              _media.cancel();
            },
            child: Text(t('取消', 'Cancel')),
          ),
        ],
      ),
    ],
    if (_error != null)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          errorText(_error!),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    LayoutBuilder(
      builder: (context, constraints) {
        final buttons = [
          FilledButton.tonalIcon(
            onPressed: _busy ? null : () => _pick(true),
            icon: const Icon(Icons.video_call_outlined),
            label: Text(t('加入影片', 'Add video')),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _pick(false),
            icon: const Icon(Icons.audio_file_outlined),
            label: Text(t('加入音訊', 'Add audio')),
          ),
        ];
        if (constraints.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.4) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [buttons[0], const SizedBox(height: 6), buttons[1]],
          );
        }
        return Row(
          children: [
            Expanded(child: buttons[0]),
            const SizedBox(width: 8),
            Expanded(child: buttons[1]),
          ],
        );
      },
    ),
    const SizedBox(height: 8),
    Row(
      children: [
        Text(
          t('時間軸', 'Timeline'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(width: 12),
        const Icon(Icons.zoom_out, size: 18),
        Expanded(
          child: Slider(
            key: const ValueKey('timeline-zoom'),
            value: _zoom,
            min: 1,
            max: 16,
            label: '${_zoom.toStringAsFixed(1)}×',
            onChanged: (value) => setState(() => _zoom = value),
          ),
        ),
        const Icon(Icons.zoom_in, size: 18),
      ],
    ),
    if (_availableGaps.isNotEmpty)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('remove-gap-list'),
          onPressed: _busy ? null : _showGaps,
          icon: const Icon(Icons.space_bar),
          label: Text('${t('移除空隙', 'Remove gaps')} (${_availableGaps.length})'),
        ),
      ),
    _timeline(),
    if (_clip != null) _selectedClipCard(_clip!),
    if (_output != null)
      Card(
        margin: const EdgeInsets.only(top: 12),
        child: ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: Text(t('匯出完成', 'Export ready')),
          trailing: IconButton(
            tooltip: t('分享／儲存匯出檔', 'Share / save exported file'),
            onPressed: _busy ? null : _share,
            icon: const Icon(Icons.share),
          ),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final videoExists = _project.clips.any((c) => c.isVideo);
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final header = _projectHeader(videoExists);
          final preview = _previewArea(videoExists);
          final transport = _transport(videoExists);
          // Keep the preview on screen on phones; short/landscape windows retain
          // a single scroll surface so controls are never trapped below the fold.
          if (constraints.maxHeight < 620) {
            return ListView(
              key: const ValueKey('editor-workspace-scroll'),
              children: [
                header,
                preview,
                transport,
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                  child: Column(children: _editingContent()),
                ),
              ],
            );
          }
          return Column(
            children: [
              header,
              preview,
              transport,
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  key: const ValueKey('editor-workspace-scroll'),
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                  children: _editingContent(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _exportOptions(StateSetter update) => LayoutBuilder(
    builder: (context, constraints) {
      final width =
          constraints.maxWidth >= 340 &&
              MediaQuery.textScalerOf(context).scale(1) <= 1.3
          ? (constraints.maxWidth - 12) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _dropdown(
            update,
            t('格式', 'Format'),
            _format,
            VideoOutputFormat.values,
            (v) => v.label,
            (v) {
              _format = v;
              if (!v.supportedCodecs.contains(_codec)) {
                _codec = v.supportedCodecs.first;
              }
            },
          ),
          _dropdown(
            update,
            t('編碼', 'Codec'),
            _codec,
            _format.supportedCodecs,
            (v) => v.label,
            (v) => _codec = v,
          ),
          _dropdown(
            update,
            t('解析度', 'Resolution'),
            _resolution,
            VideoResolution.values,
            (v) => v == VideoResolution.original
                ? t('原始解析度', 'Original')
                : '${v.maxLongEdge}px',
            (v) => _resolution = v,
          ),
          _dropdown(
            update,
            t('品質', 'Quality'),
            _quality,
            VideoQuality.values,
            (v) => switch (v) {
              VideoQuality.high => t('高畫質', 'High'),
              VideoQuality.balanced => t('標準', 'Balanced'),
              VideoQuality.compact => t('節省空間', 'Compact'),
            },
            (v) => _quality = v,
          ),
          _dropdown(
            update,
            'FPS',
            _fps,
            [24, 25, 30, 60],
            (v) => '$v',
            (v) => _fps = v,
          ),
        ].map((field) => SizedBox(width: width, child: field)).toList(),
      );
    },
  );

  Widget _dropdown<T>(
    StateSetter update,
    String label,
    T value,
    List<T> values,
    String Function(T) name,
    void Function(T) change,
  ) => SizedBox(
    width: 180,
    child: DropdownButtonFormField<T>(
      key: ValueKey('$label$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final v in values)
          DropdownMenuItem(value: v, child: Text(name(v))),
      ],
      onChanged: _busy
          ? null
          : (v) => update(() {
              change(v as T);
              _output = null;
            }),
    ),
  );

  List<({int track, double start, double end})> get _availableGaps => [
    for (final track in [
      ..._project.tracks(video: true),
      ..._project.tracks(video: false),
    ])
      for (final gap in _project.gapsOnTrack(track))
        (track: track, start: gap.start, end: gap.end),
  ];

  Future<void> _showGaps() async {
    await _live.pause();
    if (!mounted) return;
    final gaps = _availableGaps;
    final selected =
        await showModalBottomSheet<({int track, double start, double end})>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          builder: (context) => SizedBox(
            height: MediaQuery.sizeOf(context).height * .55,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    t('選擇要移除的空隙', 'Choose a gap to remove'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: gaps.length,
                    itemBuilder: (context, index) {
                      final gap = gaps[index];
                      final video = _project.clips
                          .firstWhere((c) => c.track == gap.track)
                          .isVideo;
                      final trackNumber =
                          _project.tracks(video: video).indexOf(gap.track) + 1;
                      return ListTile(
                        leading: Icon(
                          video
                              ? Icons.movie_outlined
                              : Icons.audio_file_outlined,
                        ),
                        title: Text(
                          '${video ? t('影片軌', 'Video track') : t('音軌', 'Audio')} $trackNumber',
                        ),
                        subtitle: Text('${time(gap.start)} – ${time(gap.end)}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.pop(context, gap),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
    if (selected != null && mounted) {
      await _gapMenu(selected.track, (selected.start + selected.end) / 2);
    }
  }

  Future<void> _gapMenu(int track, double position) async {
    final gap = _project.gapAt(track, position);
    if (gap == null) return;
    await _live.pause();
    if (!mounted) return;
    final remove = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.space_bar),
          title: Text(t('移除空隙', 'Remove gap')),
          subtitle: Text(
            '${time(gap.start)} – ${time(gap.end)}\n${t('此軌後方片段往前移，其他軌維持原位', 'Move later clips on this track left; keep other tracks in place')}',
          ),
          isThreeLine: true,
          onTap: () => Navigator.pop(context, true),
        ),
      ),
    );
    if (remove == true && mounted) {
      _commit(() => _project.removeGap(track, position));
    }
  }

  Widget _timeline() => LayoutBuilder(
    builder: (context, constraints) {
      final tracks = _project.tracks(video: false);
      final videos = _project.tracks(video: true);
      final width = constraints.maxWidth * _zoom;
      final origin = _project.clips.fold<double>(
        0,
        (value, clip) => math.min(value, clip.start),
      );
      final scale = width / (_timelineSpan - origin);
      final rows = [
        if (videos.isEmpty) ...[0, -1],
        for (final track in videos) ...[track, track == 0 ? -1 : -track - 3],
        ...tracks,
        if (_project.clips.any((c) => c.fadeIn > 0 || c.fadeOut > 0)) -2,
      ];
      final tickStep = math.max(1, (80 / scale).ceil());
      return SingleChildScrollView(
        key: const ValueKey('timeline-viewport'),
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          height: 30 + rows.length * 62.0,
          child: Stack(
            children: [
              for (
                var sec = (origin / tickStep).ceil() * tickStep;
                (sec - origin) * scale < width - 75;
                sec += tickStep
              )
                Positioned(
                  left: (sec - origin) * scale,
                  top: 0,
                  child: Text(
                    time(sec.toDouble()),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              Positioned(
                right: 0,
                top: 0,
                child: Text(
                  time(_timelineSpan),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 30,
                child: GestureDetector(
                  key: const ValueKey('timeline-ruler-scrub'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onTapUp: _busy
                      ? null
                      : (d) => _seek(origin + d.localPosition.dx / scale),
                  onHorizontalDragStart: _busy
                      ? null
                      : (_) => _beginTimelineScrub(),
                  onHorizontalDragUpdate: _busy
                      ? null
                      : (d) => _scrubTimelineTo(
                          origin + d.localPosition.dx / scale,
                        ),
                  onHorizontalDragEnd: _busy ? null : (_) => _seek(_position),
                  onHorizontalDragCancel: () {
                    if (_scrubbing) unawaited(_seek(_position));
                  },
                ),
              ),
              for (var row = 0; row < rows.length; row++)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 30 + row * 62.0,
                  height: 58,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onLongPressStart: _busy || rows[row] == -2
                        ? null
                        : (details) => _gapMenu(
                            rows[row] >= 0
                                ? rows[row]
                                : rows[row] == -1
                                ? 0
                                : -rows[row] - 3,
                            origin + details.localPosition.dx / scale,
                          ),
                    onSecondaryTapDown: _busy || rows[row] == -2
                        ? null
                        : (details) => _gapMenu(
                            rows[row] >= 0
                                ? rows[row]
                                : rows[row] == -1
                                ? 0
                                : -rows[row] - 3,
                            origin + details.localPosition.dx / scale,
                          ),
                    child: ColoredBox(
                      color: row.isEven
                          ? const Color(0xff202b39)
                          : const Color(0xff19232c),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          rows[row] < 0 && rows[row] != -2
                              ? t('影片原聲（連動）', 'Original (linked)')
                              : rows[row] == -2
                              ? t('效果：淡入／淡出', 'Effects: fades')
                              : videos.contains(rows[row]) ||
                                    rows[row] == 0 && videos.isEmpty
                              ? '${t('影片軌', 'Video track')} ${videos.indexOf(rows[row]) + 1}'
                              : '${t('音軌', 'Audio')} ${tracks.indexOf(rows[row]) + 1}',
                          style: const TextStyle(color: Colors.white38),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_edgePreview == null)
                for (var row = 0; row < rows.length; row++)
                  if (rows[row] >= 0)
                    for (final gap in _project.gapsOnTrack(rows[row]))
                      Positioned(
                        left: (gap.start - origin) * scale,
                        top: 32 + row * 62.0,
                        width: (gap.end - gap.start) * scale,
                        height: 54,
                        child: Tooltip(
                          message: t('點一下移除空隙', 'Tap to remove gap'),
                          child: GestureDetector(
                            key: ValueKey('gap-${rows[row]}-${gap.start}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: _busy
                                ? null
                                : () => _gapMenu(
                                    rows[row],
                                    (gap.start + gap.end) / 2,
                                  ),
                            onLongPress: _busy
                                ? null
                                : () => _gapMenu(
                                    rows[row],
                                    (gap.start + gap.end) / 2,
                                  ),
                            child: Container(
                              clipBehavior: Clip.hardEdge,
                              decoration: BoxDecoration(
                                color: const Color(0xff363242),
                                border: Border.all(
                                  color: const Color(0xff9482af),
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: LayoutBuilder(
                                builder: (context, bounds) => Center(
                                  child: bounds.maxWidth < 30
                                      ? const SizedBox.shrink()
                                      : bounds.maxWidth < 90
                                      ? const Icon(Icons.space_bar, size: 20)
                                      : Text(
                                          t('空隙 · 點擊移除', 'Gap · tap to remove'),
                                          maxLines: 2,
                                          textAlign: TextAlign.center,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xffe5d8fa),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
              for (var row = 0; row < rows.length; row++)
                for (final c
                    in _project.clips
                        .map(
                          (c) => _edgePreview?.id == c.id ? _edgePreview! : c,
                        )
                        .where(
                          (c) => rows[row] < 0 && rows[row] != -2
                              ? c.isVideo &&
                                    c.hasAudio &&
                                    c.track ==
                                        (rows[row] == -1 ? 0 : -rows[row] - 3)
                              : rows[row] == -2
                              ? c.fadeIn > 0 || c.fadeOut > 0
                              : c.track == rows[row],
                        ))
                  Positioned(
                    key: ValueKey('clip-${rows[row]}-${c.id}'),
                    left: (c.start - origin) * scale,
                    top: 32 + row * 62.0,
                    width: math.max(4, c.duration * scale),
                    height: 54,
                    child: _timelineClip(c, rows[row], scale),
                  ),
              Positioned(
                left: (_position - origin) * scale,
                top: 0,
                bottom: 0,
                child: const IgnorePointer(
                  child: ColoredBox(
                    color: Colors.amber,
                    child: SizedBox(width: 2),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _timelineClip(EditClip c, int row, double scale) {
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          onTap: _busy
              ? null
              : () => setState(() {
                  _selectPlaybackRange(id: c.id);
                  _edgePreview = null;
                }),
          onLongPress: _busy
              ? null
              : () => _menu(c, audioTrack: row < 0 && row != -2),
          onSecondaryTap: _busy
              ? null
              : () => _menu(c, audioTrack: row < 0 && row != -2),
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: _busy
              ? null
              : (d) {
                  _live.pause();
                  _moveOriginal = c;
                  _movePointerStart = d.globalPosition.dx;
                  _moveScale = scale;
                  if (c.isVideo) {
                    _scrubbing = true;
                    _resumeAfterScrub = false;
                  }
                  setState(() => _selected = c.id);
                },
          onHorizontalDragUpdate: _busy
              ? null
              : (d) {
                  final original = _moveOriginal;
                  if (original == null) return;
                  var start =
                      original.start +
                      (d.globalPosition.dx - _movePointerStart) / _moveScale;
                  if (original.isVideo) start = math.max(0, start);
                  setState(
                    () => _edgePreview = original.copyWith(start: start),
                  );
                  if (original.isVideo) {
                    try {
                      _queueTimelinePreview(
                        _project.update(_edgePreview!),
                        _position,
                      );
                    } on FormatException {
                      // Keep the last valid frame while crossing a same-track
                      // neighbor; placement validation still runs on release.
                    }
                  }
                },
          onHorizontalDragCancel: () => setState(() {
            final wasVideo = _moveOriginal?.isVideo == true;
            _moveOriginal = null;
            _edgePreview = null;
            if (wasVideo) {
              _live.setProject(_project);
              _selectPlaybackRange();
              unawaited(_seek(_position));
            }
          }),
          onHorizontalDragEnd: _busy
              ? null
              : (_) {
                  final original = _moveOriginal;
                  final moved = _edgePreview;
                  _moveOriginal = null;
                  if (original == null || moved == null) {
                    if (original?.isVideo == true) unawaited(_seek(_position));
                    return;
                  }
                  var start = moved.start;
                  for (final anchor in [
                    0.0,
                    _position,
                    ..._project.clips
                        .where((o) => o.id != original.id)
                        .expand((o) => [o.start, o.end]),
                  ]) {
                    if ((start - anchor).abs() * _moveScale < 8) {
                      start = anchor;
                      break;
                    }
                  }
                  _commit(
                    () => _project.update(original.copyWith(start: start)),
                  );
                  if (mounted) setState(() => _edgePreview = null);
                  if (original.isVideo) unawaited(_seek(_position));
                },
          child: Container(
            clipBehavior: Clip.hardEdge,
            padding: EdgeInsets.symmetric(
              vertical: 5,
              horizontal: _selected == c.id && row != -2 ? 26 : 5,
            ),
            decoration: BoxDecoration(
              color: row == -2
                  ? const Color(0xff785823)
                  : row < 0
                  ? const Color(0xff315e55)
                  : c.isVideo
                  ? const Color(0xff604584)
                  : const Color(0xff275b84),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: _selected == c.id ? Colors.amber : Colors.white24,
                width: _selected == c.id ? 2 : 1,
              ),
            ),
            child: Text(
              row == -2
                  ? '↗ ${c.fadeIn}s  ↘ ${c.fadeOut}s'
                  : '${c.volume == 0 && row != 0 ? '🔇 ' : ''}${c.label}\n${time(c.start)} – ${time(c.end)}',
              maxLines: 2,
              overflow: TextOverflow.clip,
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ),
        if (_selected == c.id && row != -2)
          for (final left in [true, false])
            Positioned(
              left: left ? 0 : null,
              right: left ? null : 0,
              top: 0,
              bottom: 0,
              width: math.min(24, math.max(4, c.duration * scale) / 2),
              child: Semantics(
                label: left
                    ? t('裁切左端', 'Trim left edge')
                    : t('裁切右端', 'Trim right edge'),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  child: GestureDetector(
                    key: ValueKey(
                      'trim-$row-${c.id}-${left ? 'left' : 'right'}',
                    ),
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragStart: _busy
                        ? null
                        : (d) {
                            _live.pause();
                            _edgeOriginal = c;
                            _edgePointerStart = d.globalPosition.dx;
                            if (c.isVideo && !left) {
                              _scrubbing = true;
                              _resumeAfterScrub = false;
                            }
                          },
                    onHorizontalDragUpdate: _busy
                        ? null
                        : (d) {
                            final original = _edgeOriginal;
                            if (original == null) return;
                            setState(
                              () => _edgePreview = _project.trimEdge(
                                original,
                                left: left,
                                delta:
                                    (d.globalPosition.dx - _edgePointerStart) /
                                    scale,
                              ),
                            );
                            if (original.isVideo && !left) {
                              setState(() => _position = _edgePreview!.end);
                              _previewTrimEnd(_edgePreview!);
                            }
                          },
                    onHorizontalDragCancel: () => setState(() {
                      _trimPreviewTimer?.cancel();
                      _trimPreviewTimer = null;
                      _pendingTrimPreview = null;
                      _edgePreview = null;
                      _edgeOriginal = null;
                      if (_scrubbing) {
                        _live.setProject(_project);
                        _selectPlaybackRange();
                        _scrubbing = false;
                        unawaited(_seek(_position));
                      }
                    }),
                    onHorizontalDragEnd: _busy
                        ? null
                        : (_) async {
                            final edited = _edgePreview;
                            _trimPreviewTimer?.cancel();
                            _trimPreviewTimer = null;
                            final followEnd =
                                _edgeOriginal?.isVideo == true && !left;
                            _pendingTrimPreview = null;
                            _edgeOriginal = null;
                            if (edited != null) {
                              _commit(() => _project.update(edited));
                            }
                            if (followEnd) {
                              try {
                                if (edited != null) {
                                  await _live.seek(
                                    edited.end,
                                    beforeBoundary: true,
                                  );
                                }
                              } catch (e) {
                                if (mounted) setState(() => _error = '$e');
                              } finally {
                                if (mounted) setState(() => _scrubbing = false);
                              }
                            }
                          },
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.amber,
                        borderRadius: BorderRadius.horizontal(
                          left: left ? const Radius.circular(6) : Radius.zero,
                          right: left ? Radius.zero : const Radius.circular(6),
                        ),
                      ),
                      child: const Center(
                        child: SizedBox(
                          width: 3,
                          height: 24,
                          child: ColoredBox(color: Colors.black87),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
