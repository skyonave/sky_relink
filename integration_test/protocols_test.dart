import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/connection/relink_log.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/platform/windows/awg_runtime.dart';
import 'package:sky_relink/src/platform/windows/routing_runtime.dart';
import 'package:sky_relink/src/profiles/profile.dart';
import 'package:sky_relink/src/profiles/profile_import.dart';
import 'package:sky_relink/src/profiles/profile_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final protocol in [
    'amneziawg',
    'vless',
    'naive',
    'hysteria2',
    'shadowsocks',
    'tuic',
    'mieru',
    'trusttunnel',
  ]) {
    testWidgets(
      '$protocol offers installation for Check and supports both modes',
      (tester) async {
        final profile = decodeSubscription(
          jsonEncode({
            'version': 1,
            'profiles': [
              {
                'id': protocol,
                'name': 'Fixture $protocol',
                'protocol': protocol,
                'server': '127.0.0.1',
                'port': 443,
                if (protocol == 'amneziawg')
                  'configuration':
                      '[Interface]\n[Peer]\nEndpoint = 127.0.0.1:443',
              },
            ],
          }),
        ).single;
        expect(resolveTunnel(profile, (_) {}), isNotNull);
        expect(canRouteProfile(profile), isTrue);
        final runtime = _Runtime();
        await tester.pumpWidget(
          RelinkApp(
            profileStore: _Profiles(profile),
            tunnelResolver: (_, _) => runtime,
            routingResolver: (_, _) => runtime,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Проверить'));
        await tester.pumpAndSettle();
        expect(find.text('Установить движок?'), findsOneWidget);
        await tester.tap(find.text('Установить'));
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        runtime.installed.complete();
        await tester.pumpAndSettle();
        expect(find.text('Рукопожатие подтверждено · 65 ms'), findsOneWidget);
        await tester.tap(find.text('Проверить'));
        await tester.pumpAndSettle();
        expect(runtime.installs, 1);
        expect(find.text('Установить движок?'), findsNothing);
        await tester.tap(find.text('Подключить'));
        await tester.pumpAndSettle();
        expect(runtime.active, profile);
        expect(find.text('Подключено'), findsOneWidget);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Туннель'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MenuItemButton, 'Правила'));
        await tester.pumpAndSettle();
        expect(find.text('Подключено'), findsOneWidget);
        expect(runtime.starts, 2);
        await tester.tap(find.text('Отключить'));
        await tester.pumpAndSettle();
        expect(runtime.active, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}

final class _Profiles implements ProfileStore {
  _Profiles(Profile profile)
    : value = (profiles: [profile], selectedId: profile.id);
  StoredProfiles value;
  @override
  Future<String> installationId() async => 'fixture';
  @override
  Future<StoredProfiles?> load() async => value;
  @override
  Future<void> save(StoredProfiles snapshot) async {
    value = snapshot;
  }
}

final class _Runtime implements TunnelRuntime {
  final installed = Completer<void>();
  int installs = 0, starts = 0;
  Profile? active;
  @override
  Future<EngineInstallState> installState() async => installed.isCompleted
      ? EngineInstallState.installed
      : EngineInstallState.missing;
  @override
  Future<void> install({InstallProgress? onProgress}) async {
    installs++;
    onProgress?.call('Копирование компонентов', .5);
    await installed.future;
  }

  @override
  Future<void> connect(Profile profile) async {
    starts++;
    active = profile;
  }

  @override
  Future<void> cancelConnect() async {
    active = null;
  }

  @override
  Future<void> disconnect() async {
    active = null;
  }

  @override
  Future<int?> check(Profile profile, {required bool connected}) async => 65;
  @override
  Future<TunnelTraffic> traffic() async => const TunnelTraffic(2000, 1000);
  @override
  Future<List<RelinkLog>> engineLogs() async => [];
}
