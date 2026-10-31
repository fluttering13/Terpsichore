import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/entrypoints/mobile/widgets/scrollable_navigation_bar.dart';

void main() {
  for (final english in [false, true]) {
    for (final scale in [1.0, 1.8]) {
      testWidgets(
        'scrolling navigation keeps icons and labels aligned (en=$english scale=$scale)',
        (tester) async {
          tester.view.physicalSize = const Size(320, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final labels = english
              ? [
                  'Home',
                  'Editor',
                  'Learn',
                  'A+B Analysis',
                  'Music Practice',
                  'Converter',
                  'Download',
                  'New feature',
                ]
              : ['首頁', '剪輯', '學習', 'A+B 分析', '純音樂練習', '影片轉檔', '平台下載', '新增功能'];
          var selected = 0;
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(320, 800),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  bottomNavigationBar: StatefulBuilder(
                    builder: (context, setState) => ScrollableNavigationBar(
                      selectedIndex: selected,
                      onDestinationSelected: (v) =>
                          setState(() => selected = v),
                      destinations: [
                        for (var i = 0; i < labels.length; i++)
                          NavigationDestination(
                            icon: Icon(
                              Icons.circle_outlined,
                              key: ValueKey('nav-icon-$i'),
                            ),
                            label: labels[i],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final y = tester
              .getCenter(find.byKey(const ValueKey('nav-icon-0')))
              .dy;
          final labelY = tester.getTopLeft(find.text(labels.first)).dy;
          for (var i = 0; i < labels.length; i++) {
            expect(
              tester.getCenter(find.byKey(ValueKey('nav-icon-$i'))).dy,
              closeTo(y, .1),
            );
            expect(
              tester.getTopLeft(find.text(labels[i])).dy,
              closeTo(labelY, .1),
            );
          }
          final scroll = find.byKey(
            const ValueKey('feature-navigation-scroll'),
          );
          await tester.drag(scroll, const Offset(-2500, 0));
          await tester.pumpAndSettle();
          await tester.tap(find.text(labels.last));
          await tester.pumpAndSettle();
          expect(selected, 7);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
