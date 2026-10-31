import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/video_editing/edit_project.dart';
import 'package:terpsichore/core/video_editing/music_alignment.dart';
import 'package:terpsichore/entrypoints/mobile/widgets/alignment_results_sheet.dart';

const video = EditClip(
  id: 'v',
  path: 'v',
  label: 'A very long dance video filename with several details.mp4',
  sourceDuration: 300,
  inPoint: 30,
  outPoint: 90,
  start: 12,
);
const audio = EditClip(
  id: 'a',
  path: 'a',
  label: 'A very long original soundtrack filename with several details.m4a',
  sourceDuration: 900,
  inPoint: 10,
  outPoint: 310,
  track: 1,
);
const matches = [MusicMatch(2.3, 84.8, .79, 57.7), MusicMatch(5, 120, .45, 55)];

void main() {
  testWidgets(
    'alignment shows reference offset on the combined video timeline',
    (tester) async {
      const a = EditClip(
        id: 'A',
        path: 'A',
        label: 'A',
        sourceDuration: 30,
        outPoint: 30,
      );
      const b = EditClip(
        id: 'B',
        path: 'B',
        label: 'B',
        sourceDuration: 30,
        outPoint: 30,
        start: 15,
        track: 2,
        isVideo: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlignmentResultsSheet(
              project: EditProject([a, b, audio]),
              video: b,
              audio: audio,
              matches: const [MusicMatch(5, 10, .9, 8)],
              onAudition: (_) async => false,
              onApply: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Combined video timeline  00:00.00 – 00:45.00'),
        findsOneWidget,
      );
      expect(
        find.text('00:20.00'),
        findsNWidgets(2),
      ); // Audio source 10+10; timeline 15+5.
      expect(find.text('Placement preview'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [320.0, 390.0, 700.0]) {
    testWidgets(
      'alignment cards fit width $width with large text and fixed actions',
      (tester) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        AlignmentSelection? applied;
        var auditions = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 850),
                textScaler: TextScaler.linear(1.8),
              ),
              child: Scaffold(
                body: AlignmentResultsSheet(
                  video: video,
                  audio: audio,
                  matches: matches,
                  onAudition: (_) async {
                    auditions++;
                    return false;
                  },
                  onApply: (v) => applied = v,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Match 1'), findsOneWidget);
        expect(find.text('Start the music here'), findsOneWidget);
        expect(find.text('Start the video here'), findsOneWidget);
        expect(
          find.text('01:34.80'),
          findsOneWidget,
        ); // Original audio 10 + 84.8.
        expect(find.text('00:14.30'), findsOneWidget); // Timeline 12 + 2.3.
        expect(find.text('Placement preview'), findsOneWidget);
        await tester.tap(find.text('Match 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Listen'));
        await tester.pumpAndSettle();
        expect(auditions, 1);
        expect(
          tester
              .widget<ChoiceChip>(
                find.ancestor(
                  of: find.text('Match 2'),
                  matching: find.byType(ChoiceChip),
                ),
              )
              .selected,
          isTrue,
        );
        await tester.scrollUntilVisible(find.byType(SwitchListTile), 180);
        await tester.pumpAndSettle();
        expect(
          find.text('-01:43.00'),
          findsOneWidget,
        ); // Ruler; details are collapsed.
        expect(find.text('02:10.00'), findsOneWidget);
        expect(find.text('00:17.00'), findsOneWidget);
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged!(
          false,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(applied?.match, same(matches[1]));
        expect(applied?.muteOriginal, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
