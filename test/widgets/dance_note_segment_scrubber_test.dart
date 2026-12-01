import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/shared_video_playback/time_range.dart';
import 'package:terpsichore/entrypoints/mobile/widgets/dance_note_segment_scrubber.dart';

void main() {
  testWidgets(
    'shows segment-relative percentage and seeks within the segment',
    (tester) async {
      Duration? seek;
      const start = Duration(seconds: 3);
      const end = Duration(seconds: 7);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DanceNoteSegmentScrubber(
              segment: TimeRange(start: start, end: end),
              position: const Duration(seconds: 5),
              onSeek: (position) => seek = position,
            ),
          ),
        ),
      );

      final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('dance-note-segment-progress')),
      );
      expect(slider.value, 50);
      expect(find.text('50%'), findsOneWidget);

      slider.onChanged!(25);
      expect(seek, const Duration(seconds: 4));
    },
  );

  testWidgets('clamps the displayed playhead to segment bounds', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DanceNoteSegmentScrubber(
            segment: TimeRange(
              start: const Duration(seconds: 3),
              end: const Duration(seconds: 7),
            ),
            position: const Duration(seconds: 9),
            onSeek: (_) {},
          ),
        ),
      ),
    );

    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('dance-note-segment-progress')),
    );
    expect(slider.value, 100);
    expect(find.text('100%'), findsOneWidget);
  });
}
