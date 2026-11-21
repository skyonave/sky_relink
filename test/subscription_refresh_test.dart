import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/connection/relink_log.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/profiles/profile.dart';
import 'package:sky_relink/src/profiles/profile_import.dart';
import 'package:sky_relink/src/profiles/profile_store.dart';

const source = (id: 'sub', host: 'server.example.test');
const url =
    'https://server.example.test/s/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
Profile profile(String id, {String? link = url, String? name}) => Profile(
  id,
  name ?? id,
  'VLESS',
  'server.example.test:443',
  protocolId: 'vless',
  subscription: source,
  subscriptionUrl: link,
);

final class Store implements ProfileStore {
  Store(this.value);
  StoredProfiles value;
  bool fail = false;
  @override
  Future<String> installationId() async => 'same-installation';
  @override
  Future<StoredProfiles?> load() async => value;
  @override
  Future<void> save(StoredProfiles snapshot) async {
    if (fail) throw StateError('disk failure');
    value = snapshot;
  }
}

final class Runtime implements TunnelRuntime {
  Runtime(this.events, {this.fail = false});
  final List<String> events;
  final bool fail;
  @override
  Future<void> connect(Profile profile) async {
    events.add('start:${profile.id}');
    if (fail) throw const TunnelError('fixture failed');
  }

  @override
  Future<void> disconnect() async {
    events.add('stop');
  }

  @override
  Future<void> cancelConnect() => disconnect();
  @override
  Future<int?> check(Profile profile, {required bool connected}) async => 10;
  @override
  Future<List<RelinkLog>> engineLogs() async => [];
  @override
  Future<void> install({InstallProgress? onProgress}) async {}
  @override
  Future<EngineInstallState> installState() async =>
      EngineInstallState.installed;
  @override
  Future<TunnelTraffic> traffic() async => const TunnelTraffic(1, 2);
}

void main() {
  Future<void> start(
    WidgetTester tester,
    Store store,
    List<String> events, {
    ProfileLoader loader = importProfiles,
    bool failSecond = false,
  }) async {
    await tester.pumpWidget(
      RelinkApp(
        profileStore: store,
        profileLoader: loader,
        tunnelResolver: (p, _) =>
            Runtime(events, fail: failSecond && p.id == 'second'),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'refresh preserves selection, active tunnel and installation identity',
    (tester) async {
      final store = Store((
        profiles: [profile('first'), profile('second')],
        selectedId: 'second',
      ));
      final events = <String>[];
      final response = Completer<List<Profile>>();
      await start(
        tester,
        store,
        events,
        loader: (input, {installationId}) async {
          expect(input, url);
          expect(await installationId!(), 'same-installation');
          return response.future;
        },
      );
      await tester.tap(find.text('Подключить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Профили'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Обновить'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      response.complete([profile('second', name: 'Updated'), profile('third')]);
      await tester.pumpAndSettle();
      expect(store.value.selectedId, 'second');
      expect(store.value.profiles.map((p) => p.id), ['second', 'third']);
      expect(events, ['start:second']);
      expect(find.text('Подписка обновлена'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final failStorage in [false, true]) {
    testWidgets(
      'failed ${failStorage ? 'save' : 'fetch'} preserves previous subscription',
      (tester) async {
        final first = profile('first');
        final store = Store((profiles: [first], selectedId: first.id));
        await start(
          tester,
          store,
          [],
          loader: (input, {installationId}) async {
            if (!failStorage)
              throw StateError('network failure containing secret URL');
            return [profile('third')];
          },
        );
        store.fail = failStorage;
        await tester.tap(find.text('Профили'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Обновить'));
        await tester.pumpAndSettle();
        expect(store.value.profiles, [first]);
        expect(store.value.selectedId, first.id);
        expect(find.textContaining('secret URL'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final fail in [false, true]) {
    testWidgets(
      'active profile selection ${fail ? 'rolls back' : 'switches'} from Connection page',
      (tester) async {
        final store = Store((
          profiles: [profile('first'), profile('second')],
          selectedId: 'first',
        ));
        final events = <String>[];
        await start(tester, store, events, failSecond: fail);
        await tester.tap(find.text('Подключить'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(OutlinedButton, 'first'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MenuItemButton, 'second'));
        await tester.pumpAndSettle();
        expect(store.value.selectedId, fail ? 'first' : 'second');
        expect(
          events,
          fail
              ? ['start:first', 'stop', 'start:second', 'stop', 'start:first']
              : ['start:first', 'stop', 'start:second'],
        );
        expect(find.text('Подключено'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('legacy source accepts its URL once and rejects another source', (
    tester,
  ) async {
    final store = Store((
      profiles: [profile('first', link: null)],
      selectedId: 'first',
    ));
    var wrong = true;
    await start(
      tester,
      store,
      [],
      loader: (input, {installationId}) async => [
        if (wrong)
          const Profile(
            'other',
            'Other',
            'VLESS',
            'other.test:443',
            subscription: (id: 'other', host: 'other.test'),
          )
        else
          profile('first'),
      ],
    );
    await tester.tap(find.text('Профили'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Обновить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), url);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Импортировать'));
    await tester.pumpAndSettle();
    expect(
      find.text('Это другая подписка. Укажите исходную ссылку.'),
      findsOneWidget,
    );
    wrong = false;
    await tester.tap(find.widgetWithText(FilledButton, 'Импортировать'));
    await tester.pumpAndSettle();
    expect(store.value.profiles.single.subscriptionUrl, url);
    await tester.pumpWidget(const SizedBox());
  });
}
