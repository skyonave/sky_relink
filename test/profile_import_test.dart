import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/platform/windows/awg_configuration.dart';
import 'package:sky_relink/src/profiles/profile_import.dart';

const configuration = '''
[Interface]
PrivateKey = client-key
Address = 10.66.0.2/32
DNS = 1.1.1.1
HeaderProtectionKey = header-key
I1 = <b 0x0102>

[Peer]
PublicKey = server-key
Endpoint = vpn.example.test:51820
AllowedIPs = 10.66.0.0/24
''';

void main() {
  test('VLESS QR preserves XHTTP and REALITY fields', () async {
    const link =
        'vless://12345678-1234-4321-8123-001122334455@[2001:db8::1]:8443?type=xhttp&security=reality&pbk=fixture&sid=12ab&sni=example.test&path=%2Ftest&mode=auto#My%20node';
    final profile = (await importProfiles(link)).single;
    expect(profile.endpoint, '[2001:db8::1]:8443');
    expect(profile.name, 'My node');
    expect(profile.credentials['shortId'], '12ab');
    expect(jsonDecode(profile.settings['xhttpOptions']!)['path'], '/test');
    expect(
      await importProfiles(link.replaceFirst('#My', '#Other'))
          .then((p) => p.single.id),
      profile.id,
    );
    await expectLater(
      importProfiles(link.replaceFirst('type=xhttp', 'type=unknown')),
      throwsFormatException,
    );
    await expectLater(
      importProfiles(link.replaceFirst('&sid=', '&extra=unknown&sid=')),
      throwsFormatException,
    );
  });
  test('Mixed subscriptions retain each granted profile', () {
    final profiles = decodeSubscription(
      jsonEncode({
        'version': 1,
        'profiles': [
          {
            'id': 'awg',
            'name': 'AWG',
            'protocol': 'amneziawg',
            'server': 'vpn.example.test',
            'port': 51820,
            'configuration': configuration,
          },
          {
            'id': 'vless',
            'name': 'VLESS',
            'protocol': 'vless',
            'server': 'vpn.example.test',
            'port': 443,
            'settings': {'security': 'REALITY'},
            'credentials': {'uuid': 'client-id'},
          },
        ],
      }),
    );
    expect(profiles.map((profile) => profile.protocolId), [
      'amneziawg',
      'vless',
    ]);
    expect(profiles.first.configuration, configuration);
    expect(profiles.last.settings['security'], 'REALITY');
  });

  test('The native profile forces both default routes and rejects hooks', () {
    final full = fullTunnelConfiguration(configuration);
    expect(full, contains('AllowedIPs = 0.0.0.0/0, ::/0'));
    expect(full, contains('I1 = <b 0x0102>'));
    final withHook = configuration.replaceFirst(
      '[Interface]',
      '[Interface]\nPreUp = arbitrary-program',
    );
    expect(() => fullTunnelConfiguration(withHook), throwsFormatException);
  });
}
