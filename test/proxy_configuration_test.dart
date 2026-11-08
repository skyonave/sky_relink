import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/platform/windows/outbound_configuration.dart';
import 'package:sky_relink/src/platform/windows/routing_configuration.dart';
import 'package:sky_relink/src/profiles/profile.dart';
import 'package:sky_relink/src/routing/routing_rules.dart';

void main() {
  const profile = Profile(
    'v',
    'VLESS',
    'VLESS',
    'vpn.example.test:35001',
    protocolId: 'vless',
    settings: {
      'transport': 'TCP',
      'security': 'REALITY',
      'serverName': 'cover.example.test',
      'flow': 'xtls-rprx-vision',
      'clientFingerprint': 'firefox',
      'realityMlkem': 'true',
    },
    credentials: {
      'uuid': 'fixture',
      'publicKey': 'public-fixture',
      'shortId': 'ab',
    },
  );
  test(
    'Global and process routes share endpoint exclusion and verified TLS',
    () {
      final config = buildProfileRoutingConfiguration(
        profile,
        InternetAddress('192.0.2.8'),
        [RoutingRule('FIREFOX.EXE')],
        fallback: RoutingAction.direct,
        strictRoute: false,
        controllerPort: 31001,
        controllerSecret: 'test',
      );
      expect(config['rules'], [
        'PROCESS-NAME,firefox.exe,Relink',
        'MATCH,DIRECT',
      ]);
      final tun = config['tun'] as Map;
      expect(tun['enable'], isFalse);
      expect(tun['strict-route'], isFalse);
      expect(tun['route-exclude-address'], ['192.0.2.8/32']);
      final proxy = (config['proxies'] as List).single as Map;
      expect(proxy['server'], '192.0.2.8');
      expect(proxy['servername'], 'cover.example.test');
      expect(proxy['client-fingerprint'], 'firefox');
      expect(proxy['flow'], 'xtls-rprx-vision');
      expect(proxy['reality-opts']['support-x25519mlkem768'], isTrue);
      expect(proxy.containsKey('skip-cert-verify'), isFalse);
    },
  );
  test(
    'Unknown transport and native protocol options fail before activation',
    () {
      final badTransport = Profile(
        'v',
        'V',
        'VLESS',
        profile.endpoint,
        protocolId: 'vless',
        settings: {...profile.settings, 'transport': 'invented'},
        credentials: profile.credentials,
      );
      expect(
        () => buildProxyOutbound(badTransport),
        throwsA(isA<TunnelError>()),
      );
      const badOption = Profile(
        'h',
        'H',
        'Hysteria 2',
        'vpn.example.test:443',
        protocolId: 'hysteria2',
        settings: {'protocolOptions': '{"unsupported-setting":true}'},
        credentials: {'password': 'fixture'},
      );
      expect(() => buildProxyOutbound(badOption), throwsA(isA<TunnelError>()));
    },
  );
  test(
    'Naive uses an authenticated private bridge and exported certificate trust',
    () {
      const naive = Profile(
        'n',
        'Naive',
        'NaiveProxy',
        'vpn.example.test:443',
        protocolId: 'naive',
        settings: {
          'transport': 'HTTP/3',
          'security': 'TLS',
          'serverName': 'vpn.example.test',
          'naiveCongestionControl': 'cubic',
          'tlsCertificate': 'PUBLIC CERTIFICATE',
        },
        credentials: {'username': 'remote-user', 'password': 'remote-secret'},
      );
      final transport = buildNaiveTransport(
        naive,
        InternetAddress('192.0.2.5'),
        socksPort: 31002,
        socksUsername: 'local-user',
        socksPassword: 'local-secret',
      );
      final inbound = (transport['inbounds'] as List).single as Map;
      expect(inbound['listen'], '127.0.0.1');
      expect(inbound['users'], [
        {'username': 'local-user', 'password': 'local-secret'},
      ]);
      final outbound = (transport['outbounds'] as List).single as Map;
      expect(outbound['server'], '192.0.2.5');
      expect(outbound['quic'], isTrue);
      expect(outbound['quic_congestion_control'], 'cubic');
      expect(outbound['tls']['certificate'], ['PUBLIC CERTIFICATE']);
      expect(outbound['tls'].containsKey('insecure'), isFalse);
      expect(() => buildProxyOutbound(naive), throwsA(isA<TunnelError>()));
    },
  );
}
