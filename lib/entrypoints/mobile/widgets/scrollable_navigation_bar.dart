import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Equal-width destinations with room for full labels, even as features grow.
class ScrollableNavigationBar extends StatefulWidget {
  const ScrollableNavigationBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });
  final List<NavigationDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  @override
  State<ScrollableNavigationBar> createState() =>
      _ScrollableNavigationBarState();
}

class _ScrollableNavigationBarState extends State<ScrollableNavigationBar> {
  final _scroll = ScrollController();
  double _itemWidth = 0, _viewportWidth = 0;
  @override
  void didUpdateWidget(covariant ScrollableNavigationBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) _revealSelected();
  }

  void _revealSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final left = widget.selectedIndex * _itemWidth;
      final right = left + _itemWidth;
      final offset = _scroll.offset;
      final target =
          (left < offset
                  ? left
                  : right > offset + _viewportWidth
                  ? right - _viewportWidth
                  : offset)
              .clamp(0.0, _scroll.position.maxScrollExtent);
      if ((target - offset).abs() > .5) _scroll.jumpTo(target);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = Theme.of(
        context,
      ).textTheme.labelMedium!.copyWith(fontWeight: FontWeight.w500);
      var labelWidth = 0.0, labelHeight = 0.0;
      for (final destination in widget.destinations) {
        final painter = TextPainter(
          text: TextSpan(text: destination.label, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        labelWidth = math.max(labelWidth, painter.width);
        labelHeight = math.max(labelHeight, painter.height);
        painter.dispose();
      }
      final width = math.max(
        math.max(96.0, labelWidth + 32),
        constraints.maxWidth / widget.destinations.length,
      );
      if (_itemWidth != width || _viewportWidth != constraints.maxWidth) {
        _itemWidth = width;
        _viewportWidth = constraints.maxWidth;
        _revealSelected();
      }
      return Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          key: const ValueKey('feature-navigation-scroll'),
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width * widget.destinations.length,
            child: NavigationBar(
              height: 80 + math.max(0, labelHeight - 16),
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              labelTextStyle: WidgetStatePropertyAll(style),
              selectedIndex: widget.selectedIndex,
              onDestinationSelected: widget.onDestinationSelected,
              destinations: widget.destinations,
            ),
          ),
        ),
      );
    },
  );
}
