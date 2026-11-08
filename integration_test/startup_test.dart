import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/connection/connection_mode.dart';
import 'package:sky_relink/src/connection/relink_log.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/platform/windows/connection_mode_store.dart';
import 'package:sky_relink/src/platform/windows/windows_startup.dart';
import 'package:sky_relink/src/profiles/profile.dart';
import 'package:sky_relink/src/profiles/profile_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'An isolated Windows startup shortcut can be changed and removed',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'relink-startup-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final folder = Directory('${root.path}/Startup');
      final old = WindowsStartup(
        directory: folder,
        executable: File("${root.path}/Тестовая сборка's/sky_relink.exe"),
      );
      const disabled = (enabled: false, tray: false, connect: false);
      const enabled = (enabled: true, tray: true, connect: true);
      expect((await old.load()).options, disabled);
      await old.save(enabled);
      expect(await old.load(), (options: enabled, currentBuild: true));
      expect(await File('${folder.path}/Sky Relink.lnk').exists(), isTrue);

      final moved = WindowsStartup(
        directory: folder,
        executable: File('${root.path}/new build/sky_relink.exe'),
      );
      expect(await moved.load(), (options: enabled, currentBuild: false));
      const updated = (enabled: true, tray: false, connect: true);
      await moved.save(updated);
      expect(await moved.load(), (options: updated, currentBuild: true));
      await moved.save(disabled);
      expect((await moved.load()).options, disabled);
      expect(await File('${folder.path}/Sky Relink.lnk').exists(), isFalse);
    },
  );

  testWidgets('Startup connects only the saved selection with a ready engine', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('relink-startup-mode-');
    addTearDown(() => root.delete(recursive: true));
    final modeStore = ConnectionModeStore(file: File('${root.path}/mode.json'));
    const first = Profile(
      'first',
      'First',
      'VLESS',
      'localhost:443',
      protocolId: 'vless',
    );
    const selected = Profile(
      'selected',
      'Selected',
      'VLESS',
      'localhost:443',
      protocolId: 'vless',
    );

    Future<Profile?> start(
      ConnectionMode mode,
      String? selectedId, {
      EngineInstallState state = EngineInstallState.installed,
      bool automatic = true,
    }) async {
      final runtime = _Runtime(state);
      final tunnel = _Runtime(EngineInstallState.installed);
      await modeStore.save(mode);
      await tester.pumpWidget(
        RelinkApp(
          connectOnStartup: automatic,
          modeStore: modeStore,
          profileStore: _Profiles((
            profiles: [first, selected],
            selectedId: selectedId,
          )),
          tunnelResolver: (_, _) => tunnel,
          routingResolver: (_, _) => runtime,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Установить движок?'), findsNothing);
      expect(tunnel.connected, isNull);
      final connected = runtime.connected;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      return connected;
    }

    expect(await start(ConnectionMode.rules, selected.id), selected);
    expect(await start(ConnectionMode.direct, selected.id), isNull);
    expect(await start(ConnectionMode.rules, 'removed'), isNull);
    expect(
      await start(
        ConnectionMode.rules,
        selected.id,
        state: EngineInstallState.missing,
      ),
      isNull,
    );
    expect(
      await start(ConnectionMode.rules, selected.id, automatic: false),
      isNull,
    );
  });
}

final class _Profiles implements ProfileStore {
  const _Profiles(this.snapshot);
  final StoredProfiles snapshot;

  @override
  Future<String> installationId() async => 'fixture';
  @override
  Future<StoredProfiles> load() async => snapshot;
  @override
  Future<void> save(StoredProfiles snapshot) async {}
}

final class _Runtime implements TunnelRuntime {
  _Runtime(this.state);
  final EngineInstallState state;
  Profile? connected;

  @override
  Future<EngineInstallState> installState() async => state;
  @override
  Future<void> install({InstallProgress? onProgress}) async {
    throw StateError('Startup must not install an engine');
  }

  @override
  Future<void> connect(Profile profile) async {
    connected = profile;
  }

  @override
  Future<void> cancelConnect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<int?> check(Profile profile, {required bool connected}) async => null;
  @override
  Future<TunnelTraffic> traffic() async => const TunnelTraffic(0, 0);
  @override
  Future<List<RelinkLog>> engineLogs() async => [];
}
