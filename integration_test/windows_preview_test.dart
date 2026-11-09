import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sky_relink/main.dart' as production;
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/connection/relink_log.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/platform/windows/windows_profile_store.dart';
import 'package:sky_relink/src/profiles/profile.dart';

void main([List<String> arguments = const []]) {
  if (arguments.contains('--advanced')) {
    production.main(arguments);
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Advanced opens separately with one compact navigation row',
    (tester) async {
      await tester.pumpWidget(const RelinkApp());
      await tester.pumpAndSettle();
      final compact = _WindowsTestWindow();
      final connect = find.text('Подключение');
      final profiles = find.text('Профили');
      final advanced = find.text('Дополнительно');
      expect(tester.getCenter(connect).dy, tester.getCenter(profiles).dy);
      expect(tester.getCenter(connect).dy, tester.getCenter(advanced).dy);
      expect(
        tester.getRect(profiles).left - tester.getRect(connect).right,
        greaterThan(12),
      );
      final mode = find.text('Туннель');
      final trigger = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Туннель'),
      );
      await tester.tap(mode);
      await tester.pumpAndSettle();
      final option = find.widgetWithText(MenuItemButton, 'Прямой');
      expect(
        tester.getTopLeft(option).dy,
        greaterThanOrEqualTo(trigger.bottom),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(option, findsNothing);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(find.text('Без VPN'), findsOneWidget);

      const channel = MethodChannel('dev.skyonet.sky_relink/window');
      await channel.invokeMethod<void>('prepareAdvanced');
      final prepared = _WindowsTestWindow('Sky Relink - Дополнительно');
      expect(prepared.isVisible, isFalse);
      await channel.invokeMethod<void>('setLanguage', 'en');
      expect(
        _WindowsTestWindow('Sky Relink - Advanced')._handle,
        prepared._handle,
      );
      await channel.invokeMethod<void>('setLanguage', 'ru');
      await tester.tap(advanced);
      await tester.pumpAndSettle();
      final dashboard = _WindowsTestWindow('Sky Relink - Дополнительно');
      await dashboard.waitUntilVisible(true);
      expect(compact.isVisible, isTrue);
      expect(dashboard.dimensions, compact.advancedDimensions);
      dashboard.post(0x0010);
      await dashboard.waitUntilVisible(false);
      expect(compact.isVisible, isTrue);
      final reopening = Stopwatch()..start();
      await tester.tap(advanced);
      await tester.pumpAndSettle();
      final reopened = _WindowsTestWindow('Sky Relink - Дополнительно');
      expect(reopened._handle, prepared._handle);
      await reopened.waitUntilVisible(true);
      debugPrint('Advanced warm reopen: ${reopening.elapsedMilliseconds} ms');
      reopened.post(0x0010);
      await reopened.waitUntilVisible(false);
    },
    skip:
        !Platform.isWindows ||
        !const bool.fromEnvironment('RELINK_TEST_NATIVE_ADVANCED'),
  );
  testWidgets(
    'Check a disconnected profile and show traffic only when connected',
    (tester) async {
      await tester.pumpWidget(const RelinkApp());
      await tester.pumpAndSettle();

      expect(find.text('Не подключено'), findsOneWidget);
      expect(find.text('V0.2.0 build 26'), findsOneWidget);
      expect(find.text('Макет'), findsNothing);
      expect(find.text('Основной'), findsOneWidget);
      expect(find.text('Пинг'), findsNothing);
      expect(find.text('Получено'), findsNothing);
      expect(find.text('Отправлено'), findsNothing);
      await tester.tap(find.text('Проверить'));
      await tester.pump();
      expect(find.text('Проверка…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.text('Не подключено'), findsOneWidget);
      expect(find.text('Узел доступен'), findsOneWidget);
      expect(find.text('37 ms'), findsOneWidget);
      expect(find.text('124 Mbps'), findsOneWidget);
      expect(find.text('38 Mbps'), findsOneWidget);
      await tester.tap(find.text('Подключить'));
      await tester.pumpAndSettle();
      expect(find.text('Подключено'), findsOneWidget);
      expect(find.text('V0.2.0 build 26'), findsOneWidget);
      expect(find.text('Полный туннель'), findsNothing);
      expect(find.text('42 ms'), findsOneWidget);
      expect(find.text('12.4 MB'), findsOneWidget);
      expect(find.text('1.8 MB'), findsOneWidget);
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scrollable.position.maxScrollExtent, 0);
      await tester.tap(find.text('Отключить'));
      await tester.pumpAndSettle();
      expect(find.text('Не подключено'), findsOneWidget);
      expect(find.text('Пинг'), findsNothing);
      expect(find.text('Узел доступен'), findsOneWidget);

      await tester.tap(find.text('Основной'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Резервный'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Подключение'));
      await tester.pumpAndSettle();

      expect(find.text('Резервный'), findsOneWidget);
      expect(find.byTooltip('vpn.example.test:35001'), findsOneWidget);
      expect(find.text('Не подключено'), findsOneWidget);
      expect(find.text('Узел доступен'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Import stays open after backdrop click and rejects invalid input',
    (tester) async {
      await tester.pumpWidget(const RelinkApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Профили'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Импорт'));
      await tester.pumpAndSettle();

      expect(find.text('Импорт профиля'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'vless://example.test');
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      expect(find.text('vless://example.test'), findsOneWidget);
      await tester.tap(find.text('Импортировать'));
      await tester.pumpAndSettle();
      expect(
        find.text('Вставьте ссылку Sky UI или конфигурацию AmneziaWG.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(find.text('Импорт профиля'), findsNothing);
    },
  );

  testWidgets(
    'An imported tunnel requests its engine and uses runtime counters',
    (tester) async {
      tester.view.physicalSize = const Size(422, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final runtime = _TestRuntime();
      await tester.pumpWidget(RelinkApp(tunnelResolver: (_, _) => runtime));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Профили'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Импорт'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        '[Interface]\n[Peer]\nEndpoint = localhost:51820',
      );
      await tester.pump();
      await tester.tap(find.text('Импортировать'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Проверить'));
      await tester.pumpAndSettle();
      expect(find.text('Установить движок?'), findsOneWidget);
      await tester.tap(find.text('Установить'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      runtime.finishInstall.complete();
      await tester.pumpAndSettle();
      expect(find.text('Рукопожатие подтверждено · 65 ms'), findsOneWidget);
      expect(find.text('Не подключено'), findsOneWidget);
      expect(find.text('124 Mbps'), findsNothing);
      expect(runtime.profile, isNull);
      expect(find.text('Дополнительно'), findsOneWidget);
      await tester.tap(find.text('Подключение'));
      await tester.pumpAndSettle();
      runtime.pendingConnect = Completer<void>();
      await tester.tap(find.text('Подключить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(runtime.profile, isNull);
      expect(find.text('Не подключено'), findsOneWidget);
      runtime.pendingConnect = null;
      await tester.tap(find.text('Подключить'));
      await tester.pumpAndSettle();
      expect(runtime.profile?.protocolId, 'amneziawg');
      expect(find.text('Подключено'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);
      runtime.recovering = true;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(runtime.profile?.protocolId, 'amneziawg');
      expect(find.text('Подключено'), findsOneWidget);
      expect(find.text('Восстанавливаем связь'), findsOneWidget);
      await tester.tap(find.text('Отключить'));
      await tester.pumpAndSettle();
      expect(runtime.profile, isNull);
      runtime.recovering = false;
      await tester.tap(find.text('Подключить'));
      await tester.pumpAndSettle();
      runtime.failTraffic = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(runtime.profile, isNull);
      expect(find.text('Не подключено'), findsOneWidget);
      expect(find.text('Туннель потерял связь'), findsOneWidget);
    },
  );

  testWidgets('Switches an active mode and restores it on failure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(422, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final events = <String>[];
    final tunnel = _TestRuntime(
      installed: true,
      name: 'tunnel',
      events: events,
    );
    final rules = _TestRuntime(installed: true, name: 'rules', events: events);
    await tester.pumpWidget(
      RelinkApp(
        tunnelResolver: (_, _) => tunnel,
        routingResolver: (_, _) => rules,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Профили'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Импорт'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      '[Interface]\n[Peer]\nEndpoint = localhost:51820',
    );
    await tester.pump();
    await tester.tap(find.text('Импортировать'));
    await tester.pumpAndSettle();

    Future<void> select(String current, String next) async {
      await tester.tap(find.widgetWithText(OutlinedButton, current));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, next));
      await tester.pumpAndSettle();
    }

    await select('Туннель', 'Правила');
    expect(events, isEmpty);
    await select('Правила', 'Туннель');
    await tester.tap(find.text('Подключить'));
    await tester.pumpAndSettle();
    expect(events, ['tunnel:start']);
    expect(find.text('Подключено'), findsOneWidget);

    rules.failConnect = true;
    await select('Туннель', 'Правила');
    expect(events, [
      'tunnel:start',
      'tunnel:stop',
      'rules:start',
      'rules:stop',
      'tunnel:start',
    ]);
    expect(find.text('Подключено'), findsOneWidget);
    expect(find.text('Тестовый сбой запуска'), findsOneWidget);

    events.clear();
    rules.failConnect = false;
    await select('Туннель', 'Правила');
    expect(events, ['tunnel:stop', 'rules:start']);
    expect(find.text('Подключено'), findsOneWidget);
    await select('Правила', 'Прямой');
    expect(events.last, 'rules:stop');
    expect(find.text('Без VPN'), findsOneWidget);
    await select('Прямой', 'Туннель');
    expect(events.last, 'tunnel:start');
    expect(find.text('Подключено'), findsOneWidget);

    await tester.tap(find.text('Отключить'));
    await tester.pumpAndSettle();
  });

  testWidgets('The custom caption closes to the tray and restores the window', (
    tester,
  ) async {
    await tester.pumpWidget(const RelinkApp());
    await tester.pumpAndSettle();
    final window = _WindowsTestWindow();
    expect(window.hasNativeCaption, isFalse);
    expect(window.clientTopInset, 0);
    expect(find.text('Sky Relink'), findsOneWidget);
    expect(window.isVisible, isTrue);
    expect(window.setFrameActive(false), isNot(0));
    expect(window.clientTopInset, 0);
    window.setFrameActive(true);
    expect(window.clientTopInset, 0);
    try {
      await tester.tap(find.byTooltip('Скрыть в трей'));
      await tester.pump();
      await window.waitUntilVisible(false);
    } finally {
      window.post(0x8001, 0x0400); // Tray callback, NIN_SELECT.
      await window.waitUntilVisible(true);
    }
    expect(window.isVisible, isTrue);
  }, skip: !Platform.isWindows);

  testWidgets('Repeated launches restore the original instance from the tray', (
    tester,
  ) async {
    await tester.pumpWidget(const RelinkApp());
    await tester.pumpAndSettle();
    final window = _WindowsTestWindow();
    await tester.tap(find.byTooltip('Скрыть в трей'));
    await tester.pump();
    try {
      await window.waitUntilVisible(false);
      await Future.wait(List.generate(3, (_) => _launchSecondInstance()));
      await window.waitUntilVisible(true);
    } finally {
      if (!window.isVisible) {
        window.post(0x8001, 0x0400); // Tray callback, NIN_SELECT.
        await window.waitUntilVisible(true);
      }
    }
  }, skip: !Platform.isWindows);

  testWidgets('Windows protects and restores saved profiles', (tester) async {
    final directory = await Directory.systemTemp.createTemp('relink-profiles-');
    addTearDown(() => directory.delete(recursive: true));
    final store = WindowsProfileStore(directory.path);
    const profile = Profile(
      'saved',
      'Saved profile',
      'AWG',
      'localhost:4567',
      protocolId: 'amneziawg',
      configuration: 'profile-test-secret',
      credentials: {'test': 'test-credential'},
      subscription: (id: 'saved-source', host: 'localhost:4567'),
    );
    const snapshot = (profiles: [profile], selectedId: 'saved');
    await store.save(snapshot);
    await store.save(snapshot);
    final bytes = await File('${directory.path}\\SkyRelink\\profiles.bin')
        .readAsBytes();
    expect(String.fromCharCodes(bytes), isNot(contains('profile-test-secret')));
    final loaded = await WindowsProfileStore(directory.path).load();
    expect(loaded?.selectedId, 'saved');
    expect(loaded?.profiles.single.configuration, 'profile-test-secret');
    expect(loaded?.profiles.single.credentials['test'], 'test-credential');
    await tester.pumpWidget(RelinkApp(profileStore: store));
    await tester.pumpAndSettle();
    expect(find.text('Saved profile'), findsOneWidget);
    expect(loaded?.profiles.single.subscription, profile.subscription);

    await tester.tap(find.text('Профили'));
    await tester.pumpAndSettle();
    expect(find.text('Подписки'), findsOneWidget);
    await tester.tap(find.byTooltip('Удалить Saved profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    final empty = await WindowsProfileStore(directory.path).load();
    expect(empty?.profiles, isEmpty);
    expect(empty?.selectedId, isNull);
  }, skip: !Platform.isWindows);
}

final class _TestRuntime implements TunnelRuntime {
  _TestRuntime({bool installed = false, this.name = 'test', this.events})
    : _installed = installed;

  final finishInstall = Completer<void>();
  final String name;
  final List<String>? events;
  bool _installed;
  bool failConnect = false;
  Profile? profile;
  bool failTraffic = false;
  bool recovering = false;
  Completer<void>? pendingConnect;

  @override
  Future<EngineInstallState> installState() async =>
      _installed ? EngineInstallState.installed : EngineInstallState.missing;

  @override
  Future<void> install({InstallProgress? onProgress}) async {
    onProgress?.call('Копирование движка', 0.55);
    await finishInstall.future;
    _installed = true;
  }

  @override
  Future<int?> check(Profile profile, {required bool connected}) async {
    expect(profile.protocolId, 'amneziawg');
    expect(connected, isFalse);
    return 65;
  }

  @override
  Future<List<RelinkLog>> engineLogs() async => [
    RelinkLog.now(LogSource.amnezia, LogLevel.info, 'Тестовая запись движка'),
  ];

  @override
  Future<void> connect(Profile profile) async {
    events?.add('$name:start');
    if (failConnect) throw const TunnelError('Тестовый сбой запуска');
    await pendingConnect?.future;
    this.profile = profile;
  }

  @override
  Future<void> cancelConnect() async {
    pendingConnect?.completeError(const TunnelError('Подключение отменено.'));
  }

  @override
  Future<void> disconnect() async {
    events?.add('$name:stop');
    profile = null;
  }

  @override
  Future<TunnelTraffic> traffic() async {
    if (failTraffic) throw const TunnelError('Туннель потерял связь');
    return TunnelTraffic(2000, 1000, recovering: recovering);
  }
}

Future<void> _launchSecondInstance() async {
  final process = await Process.start(Platform.resolvedExecutable, []);
  try {
    expect(await process.exitCode.timeout(const Duration(seconds: 8)), 0);
  } on TimeoutException {
    process.kill();
    rethrow;
  }
}

final class _WindowsTestWindow {
  _WindowsTestWindow([String windowTitle = 'Sky Relink']) {
    final user32 = DynamicLibrary.open('user32.dll');
    final findWindow = user32
        .lookupFunction<
          IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>),
          int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)
        >('FindWindowExW');
    final getOwner = user32
        .lookupFunction<
          Uint32 Function(IntPtr, Pointer<Uint32>),
          int Function(int, Pointer<Uint32>)
        >('GetWindowThreadProcessId');
    _handle = using((arena) {
      final title = windowTitle.toNativeUtf16(allocator: arena);
      final owner = arena<Uint32>();
      var hwnd = findWindow(0, 0, nullptr, title);
      while (hwnd != 0) {
        if (getOwner(hwnd, owner) != 0 && owner.value == pid) {
          return hwnd;
        }
        hwnd = findWindow(0, hwnd, nullptr, title);
      }
      throw StateError('The test runner does not own a Sky Relink window');
    });
    _isVisible = user32
        .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'IsWindowVisible',
        );
    _getWindowLong = user32
        .lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
          'GetWindowLongW',
        );
    _getWindowRect = user32
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<Int32>),
          int Function(int, Pointer<Int32>)
        >('GetWindowRect');
    _clientToScreen = user32
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<Int32>),
          int Function(int, Pointer<Int32>)
        >('ClientToScreen');
    _post = user32
        .lookupFunction<
          Int32 Function(IntPtr, Uint32, UintPtr, IntPtr),
          int Function(int, int, int, int)
        >('PostMessageW');
    _send = user32
        .lookupFunction<
          IntPtr Function(IntPtr, Uint32, UintPtr, IntPtr),
          int Function(int, int, int, int)
        >('SendMessageW');
  }

  late final int _handle;
  late final int Function(int) _isVisible;
  late final int Function(int, int) _getWindowLong;
  late final int Function(int, Pointer<Int32>) _getWindowRect;
  late final int Function(int, Pointer<Int32>) _clientToScreen;
  late final int Function(int, int, int, int) _post;
  late final int Function(int, int, int, int) _send;

  bool get isVisible => _isVisible(_handle) != 0;
  int setFrameActive(bool active) => _send(_handle, 0x0086, active ? 1 : 0, 0);
  bool get hasNativeCaption =>
      (_getWindowLong(_handle, -16) & 0x00c00000) == 0x00c00000;

  ({int width, int height}) get dimensions => using((arena) {
    final rect = arena<Int32>(4);
    if (_getWindowRect(_handle, rect) == 0)
      throw StateError('Window bounds unavailable');
    return (width: rect[2] - rect[0], height: rect[3] - rect[1]);
  });

  ({int width, int height}) get advancedDimensions => using((arena) {
    final user32 = DynamicLibrary.open('user32.dll');
    final monitorFromWindow = user32
        .lookupFunction<
          IntPtr Function(IntPtr, Uint32),
          int Function(int, int)
        >('MonitorFromWindow');
    final getMonitorInfo = user32
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<Int32>),
          int Function(int, Pointer<Int32>)
        >('GetMonitorInfoW');
    final monitor = arena<Int32>(10);
    monitor[0] = 40;
    if (getMonitorInfo(monitorFromWindow(_handle, 2), monitor) == 0) {
      throw StateError('Monitor bounds unavailable');
    }
    return (
      width: (monitor[7] - monitor[5]) * 3 ~/ 5,
      height: (monitor[8] - monitor[6]) * 3 ~/ 5,
    );
  });
  int get clientTopInset => using((arena) {
    final frame = arena<Int32>(4);
    final origin = arena<Int32>(2);
    if (_getWindowRect(_handle, frame) == 0 ||
        _clientToScreen(_handle, origin) == 0) {
      throw StateError('Reading the test window bounds failed');
    }
    return origin[1] - frame[1];
  });

  void post(int message, [int event = 0]) {
    if (_post(_handle, message, 0, event) == 0) {
      throw StateError('Posting the test window message failed');
    }
  }

  Future<void> waitUntilVisible(bool visible) async {
    final timer = Stopwatch()..start();
    while (isVisible != visible && timer.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    expect(isVisible, visible);
  }
}
