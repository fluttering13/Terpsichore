final class TimeRange {
  TimeRange({required this.start, required this.end})
    : assert(!start.isNegative),
      assert(end >= start);

  final Duration start;
  final Duration end;

  Duration get duration => end - start;

  /// Preview the boundary that actually moved; repeated drag updates do not
  /// request another frame. In particular, a stationary end is not a start edit.
  Duration? changedBoundaryFrom(TimeRange previous) {
    final startDelta = (start - previous.start).abs();
    final endDelta = (end - previous.end).abs();
    if (startDelta == Duration.zero && endDelta == Duration.zero) return null;
    return startDelta >= endDelta ? start : end;
  }

  Duration clamp(Duration position) {
    if (position < start) return start;
    if (position > end) return end;
    return position;
  }

  TimeRange normalizedWithin(Duration mediaDuration) {
    final safeEnd = end > mediaDuration ? mediaDuration : end;
    final safeStart = start > safeEnd ? safeEnd : start;
    return TimeRange(start: safeStart, end: safeEnd);
  }
}
