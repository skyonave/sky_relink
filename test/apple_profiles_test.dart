import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/platform/native/native_vpn_runtime.dart';
import 'package:sky_relink/src/profiles/profile_import.dart';

import 'package:sky_relink/src/platform/windows/routing_rule_store.dart';
import 'package:sky_relink/src/routing/routing_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Sky UI v1 through native Mac configuration', () async {
    final configs = <Object>[];
    var active = '';
    const channel = MethodChannel('dev.skyonet.sky_relink/vpn');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'prepare') return true;
          if (call.method == 'start') {
            final data = call.arguments as Map;
            active = data['id'];
            configs.add(data);
          }
          return {'id': active, 'phase': 'connected'};
        });
    final key = base64Encode(List.generate(32, (i) => i + 1));
    final profiles = <Object>[];
    for (final pair in [
      'vless TCP',
      'vless WebSocket',
      'vless gRPC',
      'vless XHTTP',
      'naive HTTP/2',
      'naive HTTP/3',
      'amneziawg UDP',
      'hysteria2 UDP',
      'shadowsocks TCP',
      'tuic UDP',
      'mieru TCP',
      'mieru UDP',
      'trusttunnel TCP',
      'trusttunnel QUIC',
    ]) {
      final id = pair.split(' ').first;
      profiles.add({
        'id': pair,
        'name': pair,
        'protocol': id,
        'server': '127.0.0.1',
        'port': 443,
        'settings': {
          'transport': pair.split(' ').last,
          'security': ['mieru', 'shadowsocks'].contains(id)
              ? 'Built-in'
              : 'TLS',
          'serverName': 'example.test',
          'websocketPath': '/',
          'grpcServiceName': 'test',
          'xhttpOptions': '{"path":"/","mode":"auto"}',
          'cipher': 'aes-128-gcm',
        },
        'credentials': {
          'uuid': '12345678-1234-4321-8123-001122334455',
          'username': 'fixture',
          'password': 'fixture',
        },
        if (id == 'amneziawg')
          'configuration':
              '[Interface]\nPrivateKey = $key\nAddress = 10.50.0.2/32\nDNS = 1.1.1.1\nHeaderProtectionKey = $key\n[Peer]\nPublicKey = $key\nEndpoint = 127.0.0.1:443\nAllowedIPs = 0.0.0.0/0',
      });
    }
    final dir = await Directory.systemTemp.createTemp('relink-matrix');
    addTearDown(() => dir.delete(recursive: true));
    final rules = RoutingRuleStore(
      file: File.fromUri(dir.uri.resolve('rules.json')),
      mac: true,
    );
    await rules.save([
      RoutingRule(
        '/Applications/Example App.app/Contents/MacOS/Example App',
        macProcess: true,
      ),
      RoutingRule('example.org', type: RoutingRuleType.domain),
      RoutingRule('192.0.2.0/24', type: RoutingRuleType.subnet),
    ], fallback: RoutingAction.direct);
    for (final profile in decodeSubscription(
      jsonEncode({'version': 1, 'profiles': profiles}),
    )) {
      expect(NativeVpnRuntime.supports(profile), isTrue);
      await MacVpnRuntime().connect(profile);
      await MacVpnRuntime(rules: rules).connect(profile);
    }
    expect(configs.length, profiles.length * 2);
    // Optional handoff to the Go parser test. Contains synthetic credentials only.
    const output = String.fromEnvironment('RELINK_TEST_PROFILES');
    if (output.isNotEmpty) File(output).writeAsStringSync(jsonEncode(configs));
  });
}
