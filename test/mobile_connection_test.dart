import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/platform/android/app_routing_page.dart';
import 'package:sky_relink/src/platform/native/native_vpn_runtime.dart';
import 'package:sky_relink/src/profiles/profile.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const vpn = MethodChannel('dev.skyonet.sky_relink/vpn');
  const profile = Profile('a', 'A', 'VLESS', 'example.test:443');
  tearDown(() {
    messenger.setMockMethodCallHandler(vpn, null);
    messenger.setMockMethodCallHandler(AndroidAppRoutes.channel, null);
  });
  test('an old success cannot pass a new failed probe', () async {
    var checked = false;
    messenger.setMockMethodCallHandler(vpn, (call) async {
      if (call.method == 'probe') {
        checked = true;
        return null;
      }
      return {
        'phase': 'connected',
        'id': 'a',
        'checkedAt': checked ? 20 : 10,
        'health': checked ? 'timeout' : 'ok',
        'delay': checked ? null : 8,
      };
    });
    await expectLater(
      NativeVpnRuntime().check(profile, connected: true),
      throwsA(isA<TunnelError>()),
    );
    expect(checked, isTrue);
  });
  test('recovery keeps the active tunnel and records its health', () async {
    messenger.setMockMethodCallHandler(
      vpn,
      (_) async => {
        'phase': 'recovering',
        'health': 'offline',
        'id': 'a',
        'tx': 5,
        'rx': 6,
      },
    );
    final runtime = NativeVpnRuntime();
    expect((await runtime.traffic()).recovering, isTrue);
    expect(runtime.latest['health'], 'offline');
  });
  testWidgets('routing draft keeps exceptions hidden by the app search', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(
      AndroidAppRoutes.channel,
      (_) async => {
        'direct': false,
        'packages': ['com.first'],
        'applications': [
          {'id': 'com.first', 'name': 'First'},
          {'id': 'com.second', 'name': 'Second'},
        ],
      },
    );
    RouteEdit? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            child: const Text('open'),
            onPressed: () async {
              result = await Navigator.push<RouteEdit>(
                context,
                MaterialPageRoute(builder: (_) => const AppRoutingPage()),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Напрямую'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'SECOND');
    await tester.pump();
    await tester.tap(find.text('Second'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(result!.after.direct, isTrue);
    expect(result!.after.packages, {'com.first', 'com.second'});
    expect(result!.before.packages, {'com.first'});
  });
}
