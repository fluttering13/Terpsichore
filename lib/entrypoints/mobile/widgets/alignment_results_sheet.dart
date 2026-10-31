import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/video_editing/edit_project.dart';
import '../../../core/video_editing/music_alignment.dart';

typedef AlignmentSelection = ({MusicMatch match, bool muteOriginal});

class AlignmentResultsSheet extends StatefulWidget {
  const AlignmentResultsSheet({
    required this.video,
    required this.audio,
    required this.matches,
    required this.onAudition,
    required this.onApply,
    this.project,
    super.key,
  });
  final EditClip video, audio;
  final EditProject? project;
  final List<MusicMatch> matches;
  final Future<bool?> Function(MusicMatch) onAudition;
  final void Function(AlignmentSelection) onApply;
  @override
  State<AlignmentResultsSheet> createState() => _AlignmentResultsSheetState();
}

class _AlignmentResultsSheetState extends State<AlignmentResultsSheet> {
  int _index = 0;
  bool _mute = true, _auditioning = false, _failed = false;
  String t(String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'en' ? en : zh;
  String time(double seconds) {
    final ms = (seconds.abs() * 1000).round();
    return '${seconds < 0 ? '-' : ''}${(ms ~/ 60000).toString().padLeft(2, '0')}:${((ms % 60000) / 1000).toStringAsFixed(2).padLeft(5, '0')}';
  }

  MusicMatch get _match => widget.matches[_index];
  void _apply() => widget.onApply((match: _match, muteOriginal: _mute));
  Future<void> _audition() async {
    setState(() {
      _auditioning = true;
      _failed = false;
    });
    bool? result;
    try {
      result = await widget.onAudition(_match);
    } catch (_) {
      result = null;
    }
    if (!mounted) return;
    setState(() {
      _auditioning = false;
      _failed = result == null;
    });
    if (result == true) _apply();
  }

  @override
  Widget build(BuildContext context) {
    final m = _match;
    final start = widget.video.start + m.videoOffset;
    final source = widget.audio.inPoint + m.audioOffset;
    final placedStart = start - m.audioOffset;
    final placedEnd = placedStart + widget.audio.duration;
    final viewStart = math.min(0.0, math.min(widget.video.start, placedStart));
    final videos =
        (widget.project?.clips ?? [widget.video])
            .where((c) => c.isVideo)
            .toList()
          ..sort((a, b) => a.track.compareTo(b.track));
    final tracks = videos.map((c) => c.track).toSet().toList();
    final videoEnd = widget.project?.videoDuration ?? widget.video.end;
    final viewEnd = math.max(videoEnd, placedEnd);
    final span = viewEnd - viewStart;
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .9,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      t('對齊音樂', 'Align music'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: t('關閉', 'Close'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      t(
                        '找到可能對上的位置。先試聽，再套用。',
                        'We found possible matches. Listen first, then apply.',
                      ),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < widget.matches.length; i++)
                          ChoiceChip(
                            label: Text('${t('候選', 'Match')} ${i + 1}'),
                            selected: _index == i,
                            onSelected: _auditioning
                                ? null
                                : (_) => setState(() {
                                    _index = i;
                                    _failed = false;
                                  }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Text(
                          t('音樂起始 → 影片起始', 'Music start → Video start'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          '${t('相似度', 'Similarity')} ${(m.score.clamp(0, 1) * 100).round()} / 100',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _startCard(
                      icon: Icons.audio_file_outlined,
                      color: const Color(0xff71cfb5),
                      label: widget.audio.label,
                      title: t('音樂從這裡開始', 'Start the music here'),
                      value: source,
                      hint: t('原音檔中的時間', 'Time in the original audio'),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.south, size: 20),
                          const SizedBox(width: 8),
                          Flexible(child: Text(t('對上', 'Lines up with'))),
                        ],
                      ),
                    ),
                    _startCard(
                      icon: Icons.movie_outlined,
                      color: const Color(0xffb9a0ff),
                      label: widget.video.label,
                      title: t('影片從這裡開始', 'Start the video here'),
                      value: start,
                      hint: t('作品時間軸上的時間', 'Time on the edit timeline'),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      t('套用後的位置', 'Placement preview'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${t('共同影片時間軸', 'Combined video timeline')}  ${time(0)} – ${time(videoEnd)}',
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 16,
                      runSpacing: 4,
                      children: [
                        _legend(
                          const Color(0xffb9a0ff),
                          t('影片軌（由上至下）', 'Video tracks (top first)'),
                        ),
                        _legend(
                          const Color(0xff71cfb5),
                          t('原音軌', 'Audio clip'),
                        ),
                        _legend(
                          const Color(0xffffce72),
                          t('對齊點', 'Match point'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Semantics(
                      label:
                          '${t('配樂從時間軸', 'Audio begins at')} ${time(placedStart)}',
                      child: SizedBox(
                        height: (tracks.length + 1) * 34.0,
                        child: CustomPaint(
                          painter: _AlignmentTracks(
                            videoOffset:
                                (widget.video.start - viewStart) / span,
                            videoFraction: widget.video.duration / span,
                            offset: (placedStart - viewStart) / span,
                            fraction: widget.audio.duration / span,
                            matchOffset: (start - viewStart) / span,
                            videos: [
                              for (final c in videos)
                                (
                                  offset: (c.start - viewStart) / span,
                                  fraction: c.duration / span,
                                  row: tracks.indexOf(c.track),
                                ),
                            ],
                            videoRows: tracks.length,
                          ),
                        ),
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(
                          time(viewStart),
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        Text(
                          time(viewEnd),
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(t('位置詳細資訊', 'Placement details')),
                      children: [
                        _rangeCard(
                          icon: Icons.open_with,
                          color: const Color(0xff71cfb5),
                          label: t(
                            '套用後仍可拖曳微調',
                            'Drag to fine-tune after applying',
                          ),
                          firstLabel: t('音軌放置起點', 'Audio placement start'),
                          first: placedStart,
                          lastLabel: t('音軌放置終點', 'Audio placement end'),
                          last: placedEnd,
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _mute,
                      title: Text(t('影片原聲靜音', 'Mute original video audio')),
                      subtitle: Text(
                        t(
                          '只聽乾淨配樂；關閉可保留現場聲音。',
                          'Hear the clean music. Turn off to keep the live sound.',
                        ),
                      ),
                      onChanged: _auditioning
                          ? null
                          : (v) => setState(() => _mute = v),
                    ),
                    Text(
                      t(
                        '套用只移動原音軌，保留裁切與音量。可再拖曳微調；超出影片範圍不會播放或匯出。若同軌重疊，會移到空白音軌。',
                        'Apply moves this audio clip, keeping its trim and volume. Drag to fine-tune. Audio outside the video range is not played or exported. Overlaps move to a free track.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      t(
                        '相似度僅供參考，不代表成功機率。',
                        'Similarity is a guide, not a probability.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_auditioning) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(t('正在準備試聽…', 'Preparing audition…')),
                    const SizedBox(height: 8),
                  ],
                  if (_failed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        t('試聽未完成，請再試一次。', 'Audition failed. Please try again.'),
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final listen = OutlinedButton.icon(
                        onPressed: _auditioning ? null : _audition,
                        icon: const Icon(Icons.play_arrow),
                        label: Text(t('試聽', 'Listen')),
                      );
                      final apply = FilledButton.icon(
                        onPressed: _auditioning ? null : _apply,
                        icon: const Icon(Icons.check),
                        label: Text(t('套用', 'Apply')),
                      );
                      if (constraints.maxWidth < 340 ||
                          MediaQuery.textScalerOf(context).scale(1) > 1.3) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [listen, const SizedBox(height: 6), apply],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: listen),
                          const SizedBox(width: 12),
                          Expanded(child: apply),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legend(Color color, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: 10, color: color),
      const SizedBox(width: 6),
      Flexible(child: Text(text)),
    ],
  );
  Widget _startCard({
    required IconData icon,
    required Color color,
    required String title,
    required double value,
    required String hint,
    required String label,
  }) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      border: Border.all(color: color.withValues(alpha: .4)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            time(value),
            style: Theme.of(context).textTheme.headlineLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(hint, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 8),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
  Widget _rangeCard({
    required IconData icon,
    required Color color,
    required String label,
    required String firstLabel,
    required double first,
    required String lastLabel,
    required double last,
  }) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      border: Border.all(color: color.withValues(alpha: .35)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            Widget stamp(String title, double value) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.labelSmall),
                const SizedBox(height: 3),
                Text(
                  time(value),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: color,
                  ),
                ),
              ],
            );
            if (constraints.maxWidth < 290 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.3) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  stamp(firstLabel, first),
                  const SizedBox(height: 12),
                  stamp(lastLabel, last),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: stamp(firstLabel, first)),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(Icons.arrow_forward, size: 18),
                ),
                Expanded(child: stamp(lastLabel, last)),
              ],
            );
          },
        ),
      ],
    ),
  );
}

class _AlignmentTracks extends CustomPainter {
  const _AlignmentTracks({
    required this.offset,
    required this.fraction,
    required this.videoOffset,
    required this.videoFraction,
    required this.matchOffset,
    required this.videos,
    required this.videoRows,
  });
  final double offset, fraction, videoOffset, videoFraction, matchOffset;
  final List<({double offset, double fraction, int row})> videos;
  final int videoRows;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    void bar(double left, double top, double width, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, width, 22),
          const Radius.circular(5),
        ),
        paint..color = color,
      );
    }

    for (var row = 0; row < videoRows; row++) {
      bar(0, 6 + row * 34.0, size.width, const Color(0xff322c44));
    }
    for (final video in videos) {
      bar(
        video.offset * size.width,
        6 + video.row * 34.0,
        video.fraction * size.width,
        const Color(0xffb9a0ff),
      );
    }
    final audioTop = 6 + videoRows * 34.0;
    bar(0, audioTop, size.width, const Color(0xff283c39));
    final x = offset.clamp(0.0, 1.0) * size.width;
    bar(
      x,
      audioTop,
      math.min(fraction * size.width, size.width - x),
      const Color(0xff71cfb5),
    );
    paint
      ..color = const Color(0xffffce72)
      ..strokeWidth = 2;
    final anchor = matchOffset * size.width;
    canvas.drawLine(Offset(anchor, 0), Offset(anchor, size.height), paint);
  }

  @override
  bool shouldRepaint(covariant _AlignmentTracks old) =>
      offset != old.offset ||
      fraction != old.fraction ||
      videoOffset != old.videoOffset ||
      videoFraction != old.videoFraction ||
      videos != old.videos ||
      videoRows != old.videoRows ||
      matchOffset != old.matchOffset;
}
