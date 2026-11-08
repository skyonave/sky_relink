import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/profiles/profile.dart';
import 'package:sky_relink/src/profiles/profile_collection.dart';
import 'package:sky_relink/src/profiles/profile_import.dart';
import 'package:sky_relink/src/profiles/profile_store.dart';

const _subscription = (id: 'sub', host: 'server.example.test');
const _first = Profile(
  'sub:first',
  'Первый',
  'AWG',
  'server.example.test',
  protocolId: 'amneziawg',
  subscription: _subscription,
);
const _second = Profile(
  'local:second',
  'Второй',
  'AWG',
  'local.example.test',
  protocolId: 'amneziawg',
);

final class _Store implements ProfileStore {
  _Store(this.snapshot);
  StoredProfiles? snapshot;
  bool failSave = false;

  @override
  Future<String> installationId() async => 'test-installation';

  @override
  Future<StoredProfiles?> load() async => snapshot;

  @override
  Future<void> save(StoredProfiles value) async {
    if (failSave) throw StateError('write failed');
    snapshot = value;
  }
}

void main() {
  Future<void> start(WidgetTester tester, _Store store) async {
    await tester.pumpWidget(RelinkApp(profileStore: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Профили'));
    await tester.pumpAndSettle();
  }

  Future<void> openDelete(WidgetTester tester, String name) async {
    await tester.tap(find.byTooltip('Удалить $name'));
    await tester.pumpAndSettle();
    expect(find.text('Удалить профиль?'), findsOneWidget);
  }

  testWidgets(
    'Groups profiles, persists deletion and keeps an empty list after restart',
    (tester) async {
      final store = _Store((
        profiles: [_first, _second],
        selectedId: _first.id,
      ));
      await start(tester, store);
      expect(find.text('Подписки'), findsOneWidget);
      expect(find.text('Отдельные профили'), findsOneWidget);

      await openDelete(tester, _first.name);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(store.snapshot!.profiles, [_first, _second]);

      await openDelete(tester, _first.name);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      expect(find.text('Подписки'), findsNothing);
      expect(store.snapshot!.profiles, [_second]);
      expect(store.snapshot!.selectedId, _second.id);

      await openDelete(tester, _second.name);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      expect(store.snapshot!.profiles, isEmpty);
      expect(store.snapshot!.selectedId, isNull);

      await tester.pumpWidget(const SizedBox());
      await start(tester, store);
      expect(find.text('Профилей пока нет'), findsOneWidget);
      await tester.tap(find.text('Подключение'));
      await tester.pumpAndSettle();
      expect(find.text('Выбрать профиль'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Подключить'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('Leaves the profile in place when storage rejects deletion', (
    tester,
  ) async {
    final store = _Store((profiles: [_first], selectedId: _first.id))
      ..failSave = true;
    await start(tester, store);
    await openDelete(tester, _first.name);
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(find.text(_first.name), findsOneWidget);
    expect(find.text('Не удалось удалить профиль с диска.'), findsOneWidget);
    expect(store.snapshot!.profiles, [_first]);
  });

  test(
    'Reimport replaces one subscription without disturbing the other sources',
    () {
      const updated = Profile(
        'sub:new',
        'Обновлённый',
        'AWG',
        'server.example.test',
        subscription: _subscription,
      );
      const other = Profile(
        'other:first',
        'Другая',
        'AWG',
        'other.example.test',
        subscription: (id: 'other', host: 'other.example.test'),
      );
      expect(mergeProfiles([_first, _second, other], [updated]), [
        _second,
        other,
        updated,
      ]);
    },
  );

  test('The same server profile has a distinct ID in each subscription', () {
    const body =
        '{"version":1,"profiles":[{"id":"profile","name":"Test","protocol":"vless","server":"example.test","port":443}]}';
    final first = decodeSubscription(body, source: _subscription).single;
    final second = decodeSubscription(
      body,
      source: (id: 'other', host: _subscription.host),
    ).single;
    expect(first.subscription, _subscription);
    expect(first.id, isNot(second.id));
  });
}
