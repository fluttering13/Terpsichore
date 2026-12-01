import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:terpsichore/entrypoints/mobile/screens/dance_notes_screen.dart';
import 'package:terpsichore/infrastructure/engagement/emotion_backmail_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('dance notes list and editor use English app labels', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('dance_notes_en_'),
    ))!;
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final previousLanguage = EmotionBackmailService.language.value;
    EmotionBackmailService.language.value = AppLanguage.english;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => directory.path,
    );
    addTearDown(() async {
      EmotionBackmailService.language.value = previousLanguage;
      messenger.setMockMethodCallHandler(pathProvider, null);
      await directory.delete(recursive: true);
    });

    await tester.pumpWidget(const MaterialApp(home: DanceNotesScreen()));
    Future<void> pumpUntil(Finder finder) async {
      for (
        var attempt = 0;
        attempt < 100 && finder.evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
    }

    await pumpUntil(find.text('No notes yet'));
    expect(find.text('Dance notes'), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await pumpUntil(find.text('Add note entry'));
    expect(find.text('New note'), findsAtLeastNWidgets(1));
    expect(find.text('Title'), findsOneWidget);
    expect(find.text('Add tag'), findsOneWidget);
    expect(find.text('Add video'), findsOneWidget);
    expect(find.text('Add note entry'), findsOneWidget);
  });
}
