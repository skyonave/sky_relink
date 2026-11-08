import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/connection/connection_mode.dart';
import 'package:sky_relink/src/platform/windows/connection_mode_store.dart';
import 'package:sky_relink/src/platform/windows/routing_configuration.dart';
import 'package:sky_relink/src/platform/windows/routing_rule_store.dart';
import 'package:sky_relink/src/platform/windows/routing_settings_store.dart';
import 'package:sky_relink/src/routing/routing_page.dart';
import 'package:sky_relink/src/routing/routing_rules.dart';
import 'package:sky_relink/src/settings/settings_page.dart';
import 'package:sky_relink/src/ui/relink_theme.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Destination exceptions can be saved, edited and removed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = await Directory.systemTemp.createTemp('relink-route-ui-');
    final file = File('${directory.path}/process-rules.json');
    final store = RoutingRuleStore(file: file);
    await file.writeAsString('["Browser.EXE"]');
    try {
      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: relinkTheme(),
            home: Scaffold(
              body: SingleChildScrollView(child: RoutingPage(store: store)),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> submit(String value) async {
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .updateEditingValue(
              TextEditingValue(
                text: value,
                selection: TextSelection.collapsed(offset: value.length),
              ),
            );
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          value,
        );
        final save = find.widgetWithText(FilledButton, 'Сохранить');
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
        await tester.tap(save);
        await tester.pumpAndSettle();
      }

      Future<void> add(String type, String value) async {
        expect(find.byType(Dialog), findsNothing);
        await tester.tap(find.text('Добавить исключение'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Тип исключения'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MenuItemButton, type));
        await tester.pumpAndSettle();
        await submit(value);
      }

      await open();
      await add('Домен', 'https://example.com');
      expect(find.text('Введите домен в формате example.com.'), findsOneWidget);
      await submit('Example.COM.');
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('example.com'), findsOneWidget);
      await add('IP или подсеть', '2001:db8::99/64');
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('2001:db8::/64'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await open();
      expect(find.text('Browser.EXE'), findsOneWidget);
      await tester.tap(find.text('example.com'));
      await tester.pumpAndSettle();
      await submit('example.org');
      expect(find.text('example.org'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, '2001:db8::/64'),
          matching: find.byTooltip('Удалить исключение'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Всё через VPN'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Всё напрямую'));
      await tester.pumpAndSettle();
      expect(find.text('Домен · Через VPN'), findsOneWidget);
      final saved = await store.load();
      expect(saved.fallback, RoutingAction.direct);
      expect(saved.rules.map((rule) => rule.target), [
        'browser.exe',
        'example.org',
      ]);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await directory.delete(recursive: true);
    }
  });

  testWidgets(
    'Strict routing persists and reaches the generated configuration',
    (tester) async {
      final directory = await Directory.systemTemp.createTemp(
        'relink-settings-',
      );
      final file = File('${directory.path}/routing-settings.json');
      final store = RoutingSettingsStore(file: file);
      try {
        Future<void> openSettings({bool expectUnchecked = false}) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: relinkTheme(),
              home: Scaffold(body: SettingsPage(store: store)),
            ),
          );
          if (expectUnchecked) {
            expect(
              find.byWidgetPredicate(
                (widget) => widget is Checkbox && widget.value == true,
              ),
              findsNothing,
            );
          }
          await tester.pumpAndSettle();
        }

        await openSettings();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
        await tester.tap(find.text('Строгая маршрутизация'));
        await tester.pumpAndSettle();
        expect(
          await RoutingSettingsStore(file: file).loadStrictRoute(),
          isFalse,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await openSettings(expectUnchecked: true);
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

        const source = '''
[Interface]
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 10.66.0.2/32
DNS = 1.1.1.1
HeaderProtectionKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=

[Peer]
PublicKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Endpoint = 127.0.0.1:51820
''';
        Future<bool> nativeStrictRoute() async {
          final config = buildRoutingConfiguration(
            source,
            InternetAddress.loopbackIPv4,
            [],
            strictRoute: await store.loadStrictRoute(),
            controllerPort: 34567,
            controllerSecret: 'isolated-test',
          );
          return (config['tun'] as Map)['strict-route'] as bool;
        }

        expect(await nativeStrictRoute(), isFalse);
        await tester.tap(find.text('Строгая маршрутизация'));
        await tester.pumpAndSettle();
        expect(await nativeStrictRoute(), isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await directory.delete(recursive: true);
      }
    },
  );
  testWidgets('The last mode survives application reconstruction', (
    tester,
  ) async {
    final directory = await Directory.systemTemp.createTemp('relink-mode-');
    final file = File('${directory.path}/connection-mode.json');
    final store = ConnectionModeStore(file: file);
    try {
      await store.save(ConnectionMode.rules);
      await tester.pumpWidget(RelinkApp(modeStore: store));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, 'Правила'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Правила'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Прямой'));
      await tester.pumpAndSettle();
      expect(
        await ConnectionModeStore(file: file).load(),
        ConnectionMode.direct,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        RelinkApp(modeStore: ConnectionModeStore(file: file)),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, 'Прямой'), findsOneWidget);
      expect(find.text('Без VPN'), findsOneWidget);
      expect(find.text('Подключено'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await directory.delete(recursive: true);
    }
  });
}
