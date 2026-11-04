import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/shared_video_playback/time_range.dart';

TimeRange range(double startMs, double endMs) => TimeRange(
  start: Duration(milliseconds: startMs.round()),
  end: Duration(milliseconds: endMs.round()),
);

void main() {
  test('right-handle drag never returns the start on repeated updates', () {
    var trim = range(2000, 8000);
    final previews = <Duration>[];
    // Includes movement smaller than the player's millisecond precision,
    // repeated values at the media end, and reversing the drag direction.
    for (final end in [8500.0, 8500.2, 9000.0, 10000.0, 10000.0, 9500.0]) {
      final next = range(2000, end);
      final preview = next.changedBoundaryFrom(trim);
      if (preview != null) previews.add(preview);
      trim = next;
    }
    expect(previews, [
      const Duration(milliseconds: 8500),
      const Duration(milliseconds: 9000),
      const Duration(milliseconds: 10000),
      const Duration(milliseconds: 9500),
    ]);
  });

  test(
    'left handle still previews its new start and ignores stationary input',
    () {
      var trim = range(2000, 8000);
      final previews = <Duration>[];
      for (final start in [2500.0, 2500.1, 3000.0, 2500.0]) {
        final next = range(start, 8000);
        final preview = next.changedBoundaryFrom(trim);
        if (preview != null) previews.add(preview);
        trim = next;
      }
      expect(previews, [
        const Duration(milliseconds: 2500),
        const Duration(milliseconds: 3000),
        const Duration(milliseconds: 2500),
      ]);
    },
  );
}
