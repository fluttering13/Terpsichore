import 'dart:async';

import 'package:flutter/material.dart';

final class DictationWaveform extends StatefulWidget {
  const DictationWaveform({
    super.key,
    required this.readDecibels,
    required this.label,
  });

  final Future<double> Function() readDecibels;
  final String label;

  @override
  State<DictationWaveform> createState() => _DictationWaveformState();
}

final class _DictationWaveformState extends State<DictationWaveform> {
  List<double> _levels = List.filled(28, 0);
  late final Timer _timer;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 80), (_) => _sample());
  }

  Future<void> _sample() async {
    if (_reading) return;
    _reading = true;
    try {
      final db = await widget.readDecibels();
      if (!mounted) return;
      final level = db.isFinite ? ((db + 55) / 55).clamp(0.0, 1.0) : 0.0;
      setState(() => _levels = [..._levels.skip(1), level]);
    } catch (_) {
      // The recorder may already be stopping when this sample is requested.
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: widget.label,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: colors.surfaceContainerHighest,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: SizedBox(
            width: 240,
            height: 48,
            child: RepaintBoundary(
              child: CustomPaint(painter: _LevelBars(_levels, colors.primary)),
            ),
          ),
        ),
      ),
    );
  }
}

final class _LevelBars extends CustomPainter {
  const _LevelBars(this.levels, this.color);

  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / levels.length;
    final paint = Paint()
      ..color = color
      ..strokeWidth = (step * 0.55).clamp(1.0, 4.0)
      ..strokeCap = StrokeCap.round;
    final center = size.height / 2;
    for (final (index, level) in levels.indexed) {
      final x = (index + 0.5) * step;
      final height = level * (center - 2);
      canvas.drawLine(
        Offset(x, center - height),
        Offset(x, center + height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LevelBars oldDelegate) =>
      levels != oldDelegate.levels || color != oldDelegate.color;
}
