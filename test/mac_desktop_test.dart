import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/app/relink_app.dart';
import 'package:sky_relink/src/connection/connection_page.dart';
import 'package:sky_relink/src/platform/native/native_vpn_runtime.dart';
import 'package:sky_relink/src/platform/windows/routing_rule_store.dart';
import 'package:sky_relink/src/profiles/profile_import.dart';
import 'package:sky_relink/src/routing/routing_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Mac uses compact desktop navigation at minimum width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 310);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const RelinkApp());
    await tester.pumpAndSettle();
    expect(find.byType(ConnectionPage), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.byIcon(Icons.dns_outlined).first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.qr_code_scanner), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
  }, skip: !Platform.isMacOS);

  test('Mac rules survive storage and reach both probe and tunnel', () async {
    final dir = await Directory.systemTemp.createTemp('relink-rules');
    addTearDown(() => dir.delete(recursive: true));
    final store = RoutingRuleStore(
      file: File.fromUri(dir.uri.resolve('rules.json')),
      mac: true,
    );
    const path = '/Applications/Example App.app/Contents/MacOS/Example App';
    await store.save([
      RoutingRule('Safari', macProcess: true),
      RoutingRule(path, macProcess: true),
      RoutingRule('example.org', type: RoutingRuleType.domain),
      RoutingRule('192.0.2.1/24', type: RoutingRuleType.subnet),
    ], fallback: RoutingAction.direct);
    for (final bad in [
      'a,b',
      '../bin/app',
      '/Applications/App.app',
      'bad\nname',
    ]) {
      expect(() => RoutingRule(bad, macProcess: true), throwsFormatException);
    }
    final profile = decodeSubscription(
      jsonEncode({
        'version': 1,
        'profiles': [
          {
            'id': 'fixture',
            'name': 'fixture',
            'protocol': 'shadowsocks',
            'server': '127.0.0.1',
            'port': 443,
            'settings': {
              'transport': 'TCP',
              'security': 'Built-in',
              'cipher': 'aes-128-gcm',
            },
            'credentials': {'password': 'fixture'},
          },
        ],
      }),
    ).single;
    final methods = <String>[];
    const channel = MethodChannel('dev.skyonet.sky_relink/vpn');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      if (call.method == 'prepare') return true;
      if (call.method == 'status')
        return {'phase': 'connected', 'id': profile.id};
      final config =
          jsonDecode((call.arguments as Map)['config'] as String) as Map;
      expect(config['rules'], [
        'PROCESS-PATH,$path,Relink',
        'PROCESS-NAME,Safari,Relink',
        'DOMAIN-SUFFIX,example.org,Relink',
        'IP-CIDR,192.0.2.0/24,Relink',
        'MATCH,DIRECT',
      ]);
      expect(config['dns']['enhanced-mode'], 'fake-ip');
      return call.method == 'check' ? 17 : null;
    });
    final runtime = MacVpnRuntime(rules: store);
    expect(await runtime.check(profile, connected: false), 17);
    expect(methods, ['check']);
    await runtime.connect(profile);
    expect(methods, ['check', 'prepare', 'start', 'status']);
  });
}
