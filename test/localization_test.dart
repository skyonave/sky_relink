import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/localization/relink_locale.dart';
import 'package:sky_relink/src/localization/relink_strings.dart';
import 'package:sky_relink/src/platform/windows/routing_settings_store.dart';
import 'package:sky_relink/src/settings/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const window = MethodChannel('dev.skyonet.sky_relink/window');
  tearDown(() => activeLanguage = RelinkLanguage.russian);

  test(
    'locale survives restart and publishes its code to the window bridge',
    () async {
      final directory = await Directory.systemTemp.createTemp('relink-locale-');
      addTearDown(() => directory.delete(recursive: true));
      final messages = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(window, (call) async {
        expect(call.method, 'setLanguage');
        messages.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(window, null));
      final file = File('${directory.path}/language');
      final first = RelinkLocale(file: file);
      await first.load();
      expect(first.language, RelinkLanguage.russian);
      await first.select(RelinkLanguage.english);
      expect(messages, ['en']);

      final restarted = RelinkLocale(file: file);
      await restarted.load();
      expect(restarted.language, RelinkLanguage.english);
      restarted.accept('invalid');
      expect(restarted.language, RelinkLanguage.english);
      await restarted.select(RelinkLanguage.russian);
      expect(messages, ['en', 'ru']);
    },
  );

  testWidgets(
    'main window switches language without losing the selected page',
    (tester) async {
      final locale = RelinkLocale();
      await tester.pumpWidget(RelinkApp(locale: locale));
      await tester.pumpAndSettle();
      expect(find.text('Не подключено'), findsOneWidget);
      await tester.tap(find.text('Профили'));
      await tester.pumpAndSettle();
      expect(find.text('Импорт'), findsOneWidget);

      locale.accept('en');
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('en'),
      );
      expect(find.text('Profiles'), findsWidgets);
      expect(find.text('Import'), findsOneWidget);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(find.text('Import profile'), findsOneWidget);
      expect(find.text('Link or configuration'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      locale.accept('ru');
      await tester.pumpAndSettle();
      expect(find.text('Импорт'), findsOneWidget);
    },
  );

  testWidgets('settings can select English and switch back to Russian', (
    tester,
  ) async {
    final locale = RelinkLocale();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: locale,
            builder: (_, _) => SettingsPage(
              locale: locale,
              store: RoutingSettingsStore(
                file: File('build/localization-test-settings.json'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Русский'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'English'));
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Strict routing'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'English'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Русский'));
    await tester.pumpAndSettle();
    expect(find.text('Язык'), findsOneWidget);
  });

  test(
    'diagnostic parameters are interpolated and cancellation stays typed',
    () {
      const cancelled = TunnelError.cancelled();
      expect(cancelled.message, 'Подключение отменено.');
      activeLanguage = RelinkLanguage.english;
      expect(cancelled.cancelled, true);
      expect(cancelled.message, 'Connection cancelled.');
      expect(
        tr(TextId.engineProbeFailed, [23]),
        'Could not run the engine check (exit 23).',
      );
    },
  );
}
