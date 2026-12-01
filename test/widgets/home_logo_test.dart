import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/core/saved_projects/saved_project.dart';
import 'package:terpsichore/entrypoints/mobile/screens/home_screen.dart';
import 'package:terpsichore/infrastructure/engagement/emotion_backmail_service.dart';
import 'package:terpsichore/infrastructure/saved_projects/local_dance_note_store.dart';
import 'package:terpsichore/infrastructure/saved_projects/local_saved_project_store.dart';

void main() {
  testWidgets(
    'home overview counts saved notes and refreshes practice totals',
    (tester) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('home_overview_'),
      ))!;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await directory.delete(recursive: true);
      });
      const notes = LocalDanceNoteStore();
      final projects = LocalSavedProjectStore.instance;
      await tester.runAsync(() async {
        final note = DanceNote(
          id: 'saved',
          createdAt: DateTime(2026),
          title: '練舞筆記',
          tags: [],
          entries: [],
        );
        await notes.save(note);
        await notes.saveDraft(
          DanceNote(
            id: 'draft',
            createdAt: note.createdAt,
            title: '',
            tags: [],
            entries: [],
          ),
          '',
        );
        for (final mode in SavedProjectMode.values) {
          await projects.save(name: mode.name, mode: mode, data: {});
        }
      });

      Future<void> pumpHome({required bool active}) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(onOpenFeature: (_) {}, active: active),
          ),
        ),
      );
      Future<void> expectCount(String label, int value) async {
        final count = find.descendant(
          of: find.widgetWithText(Card, label),
          matching: find.text('$value'),
        );
        for (
          var attempt = 0;
          attempt < 100 && count.evaluate().isEmpty;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(count, findsOneWidget);
      }

      await pumpHome(active: true);
      expect(
        tester.getTopLeft(find.text('總覽')).dy,
        lessThan(tester.getTopLeft(find.text('紀錄筆記')).dy),
      );
      await expectCount('筆記', 1);
      await expectCount('練習記錄', 2);
      await pumpHome(active: false);
      await tester.runAsync(
        () => projects.save(
          name: 'New practice',
          mode: SavedProjectMode.learning,
          data: {},
        ),
      );
      await pumpHome(active: true);
      await expectCount('練習記錄', 3);
    },
  );

  testWidgets('home logo follows the 100-day consecutive login threshold', (
    tester,
  ) async {
    final previous = EmotionBackmailService.onlineStreak.value;
    addTearDown(() => EmotionBackmailService.onlineStreak.value = previous);
    EmotionBackmailService.onlineStreak.value = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeScreen(onOpenFeature: (_) {})),
      ),
    );

    String logo() =>
        (tester.widget<Image>(find.byType(Image)).image as AssetImage)
            .assetName;
    expect(logo(), 'asset/logo.png');
    for (final days in [99, 100, 101, 1]) {
      EmotionBackmailService.onlineStreak.value = days;
      await tester.pump();
      expect(logo(), days >= 100 ? 'asset/logo2.png' : 'asset/logo.png');
    }
  });
}
