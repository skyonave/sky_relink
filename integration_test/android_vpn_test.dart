import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sky_relink/src/platform/android/android_vpn_runtime.dart';
import 'package:sky_relink/src/profiles/profile.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const cert = String.fromEnvironment('RELINK_VPN_TEST_CERT');
  testWidgets(
    'Android sends traffic through VLESS and Naive and releases the VPN',
    (tester) async {
      final profiles = [
        const Profile(
          'vpn-fixture-vless',
          'VLESS fixture',
          'VLESS',
          '10.0.2.2:43481',
          protocolId: 'vless',
          settings: {'transport': 'TCP', 'security': 'None'},
          credentials: {'uuid': 'aaaa1111-1234-4321-8123-001122334455'},
        ),
        for (final transport in ['HTTP/2', 'HTTP/3'])
          Profile(
            'vpn-fixture-naive-$transport',
            'Naive fixture',
            'NaiveProxy',
            '10.0.2.2:43482',
            protocolId: 'naive',
            settings: {
              'transport': transport,
              'security': 'TLS',
              'serverName': 'relink.test',
              'tlsCertificate': utf8.decode(base64Decode(cert)),
            },
            credentials: {'username': 'fixture', 'password': 'fixture-pass'},
          ),
        if (const String.fromEnvironment('RELINK_VPN_TEST_AWG') != '')
          Profile(
            'vpn-fixture-awg',
            'AWG 3.1 fixture',
            'AmneziaWG',
            '127.0.0.1:43484',
            protocolId: 'amneziawg',
            configuration: utf8.decode(
              base64Decode(const String.fromEnvironment('RELINK_VPN_TEST_AWG')),
            ),
          ),
      ];
      for (final profile in profiles) {
        final runtime = AndroidVpnRuntime();
        try {
          await runtime.connect(profile);
          expect((await AndroidVpnRuntime.status())['id'], profile.id);
          // The host sends a request from Android's shell UID through the VPN.
          final socket = await Socket.connect(
            '10.0.2.2',
            43483,
            timeout: const Duration(seconds: 5),
          );
          try {
            socket.write('GET /verify HTTP/1.0\r\nHost: fixture\r\n\r\n');
            await socket.flush();
            final response = await utf8.decoder
                .bind(socket.timeout(const Duration(seconds: 20)))
                .join();
            expect(
              response,
              contains('EXTERNAL_TRAFFIC_OK'),
              reason: profile.id,
            );
          } finally {
            socket.destroy();
          }
        } finally {
          await runtime.disconnect();
        }
        expect((await AndroidVpnRuntime.status())['phase'], 'idle');
      }
    },
    skip: !Platform.isAndroid || cert.isEmpty,
  );
}
