import 'package:flutter/material.dart';

import '../../../core/shared_video_playback/time_range.dart';

/// Lets a dancer inspect a saved note segment using segment-relative progress.
class DanceNoteSegmentScrubber extends StatelessWidget {
  const DanceNoteSegmentScrubber({
    super.key,
    required this.segment,
    required this.position,
    required this.onSeek,
  });

  final TimeRange segment;
  final Duration position;
  final ValueChanged<Duration> onSeek;

  double get progress => segment.duration <= Duration.zero
      ? 0
      : ((position - segment.start).inMilliseconds /
                segment.duration.inMilliseconds *
                100)
            .clamp(0.0, 100.0);

  Duration positionAt(double percent) =>
      segment.start +
      Duration(
        milliseconds: (segment.duration.inMilliseconds * percent / 100).round(),
      );

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Slider(
          key: const ValueKey('dance-note-segment-progress'),
          value: progress,
          max: 100,
          divisions: 1000,
          label: '${progress.round()}%',
          onChanged: (value) => onSeek(positionAt(value)),
        ),
      ),
      SizedBox(
        width: 44,
        child: Text('${progress.round()}%', textAlign: TextAlign.end),
      ),
    ],
  );
}
