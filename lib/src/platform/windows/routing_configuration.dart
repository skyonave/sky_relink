import 'dart:io';

import '../../profiles/profile.dart';
import '../../routing/routing_rules.dart';
import 'awg_configuration.dart';
import 'outbound_configuration.dart';

const routingTunName = 'SkyRelinkRules';

Map<String, Object?> buildProfileRoutingConfiguration(
  Profile profile,
  InternetAddress endpointAddress,
  List<RoutingRule> rules, {
  RoutingAction fallback = RoutingAction.tunnel,
  bool strictRoute = true,
  required int controllerPort,
  required String controllerSecret,
  int? naiveSocksPort,
  String? naiveSocksUsername,
  String? naiveSocksPassword,
}) {
  if (profile.protocolId == 'amneziawg') {
    return buildRoutingConfiguration(
      profile.configuration!,
      endpointAddress,
      rules,
      fallback: fallback,
      strictRoute: strictRoute,
      controllerPort: controllerPort,
      controllerSecret: controllerSecret,
    );
  }
  return _networkConfiguration(
    proxy: buildProxyOutbound(
      profile,
      serverAddress: endpointAddress,
      naiveSocksPort: naiveSocksPort,
      naiveSocksUsername: naiveSocksUsername,
      naiveSocksPassword: naiveSocksPassword,
    ),
    endpointAddress: endpointAddress,
    rules: rules,
    fallback: fallback,
    strictRoute: strictRoute,
    controllerPort: controllerPort,
    controllerSecret: controllerSecret,
    dns: const ['1.1.1.1', '9.9.9.9'],
    mtu: 1500,
  );
}

Map<String, Object?> buildRoutingConfiguration(
  String source,
  InternetAddress endpointAddress,
  List<RoutingRule> rules, {
  RoutingAction fallback = RoutingAction.tunnel,
  bool strictRoute = true,
  required int controllerPort,
  required String controllerSecret,
}) {
  final fields = <String, String>{};
  for (final line in fullTunnelConfiguration(source).split('\n')) {
    final index = line.indexOf(' = ');
    if (index > 0) fields[line.substring(0, index)] = line.substring(index + 3);
  }
  final endpoint = Uri.parse('udp://${fields['Endpoint']}');
  final addresses = fields['Address']!
      .split(',')
      .map((item) => item.trim().split('/').first)
      .toList();
  final ipv4 = addresses
      .where(
        (ip) => InternetAddress.tryParse(ip)?.type == InternetAddressType.IPv4,
      )
      .firstOrNull;
  final ipv6 = addresses
      .where(
        (ip) => InternetAddress.tryParse(ip)?.type == InternetAddressType.IPv6,
      )
      .firstOrNull;
  if (ipv4 == null || endpoint.port < 1)
    throw const FormatException('Invalid AWG addresses');
  final dns = fields['DNS']!.split(',').map((item) => item.trim()).toList();
  final mtu = int.tryParse(fields['MTU'] ?? '') ?? 1280;
  const options = {
    'Jc',
    'Jmin',
    'Jmax',
    'S1',
    'S2',
    'S3',
    'S4',
    'H1',
    'H2',
    'H3',
    'H4',
    'I1',
    'I2',
    'I3',
    'I4',
    'I5',
    'HeaderProtectionKey',
    'ContentPaddingAddition',
    'RandomTrailers',
    'DisableCookies',
    'RekeyAfterTime',
    'RekeyTimeout',
    'RejectAfterTime',
    'KeepaliveTimeout',
    'MaxHandshakeAttempts',
  };
  return _networkConfiguration(
    proxy: {
      'name': 'Relink',
      'type': 'wireguard',
      'server': endpointAddress.address,
      'port': endpoint.port,
      'ip': ipv4,
      if (ipv6 != null) 'ipv6': ipv6,
      'private-key': fields['PrivateKey'],
      'public-key': fields['PublicKey'],
      if (fields['PresharedKey'] case final psk?) 'pre-shared-key': psk,
      if (int.tryParse(fields['PersistentKeepalive'] ?? '')
          case final interval?)
        'persistent-keepalive': interval,
      'udp': true,
      'mtu': mtu,
      'remote-dns-resolve': true,
      'dns': dns,
      'amnezia-wg-option': {
        'version': 3,
        for (final entry in fields.entries.where(
          (entry) => options.contains(entry.key),
        ))
          entry.key
              .replaceAllMapped(
                RegExp(r'([a-z])([A-Z])'),
                (match) => '${match[1]}-${match[2]}',
              )
              .toLowerCase(): switch (entry.value.toLowerCase()) {
            'on' || 'true' => true,
            'off' || 'false' => false,
            _ => int.tryParse(entry.value) ?? entry.value,
          },
      },
    },
    endpointAddress: endpointAddress,
    rules: rules,
    fallback: fallback,
    strictRoute: strictRoute,
    controllerPort: controllerPort,
    controllerSecret: controllerSecret,
    dns: dns,
    mtu: mtu,
  );
}

Map<String, Object?> _networkConfiguration({
  required Map<String, Object?> proxy,
  required InternetAddress endpointAddress,
  required List<RoutingRule> rules,
  required RoutingAction fallback,
  required bool strictRoute,
  required int controllerPort,
  required String controllerSecret,
  required List<String> dns,
  required int mtu,
}) => {
  'allow-lan': false,
  'mode': 'rule',
  'log-level': 'warning',
  'ipv6': true,
  'find-process-mode': 'always',
  'external-controller': '127.0.0.1:$controllerPort',
  'secret': controllerSecret,
  'profile': {'store-selected': false, 'store-fake-ip': false},
  if (rules.any((rule) => rule.type == RoutingRuleType.domain))
    'sniffer': {
      'enable': true,
      'parse-pure-ip': true,
      'force-dns-mapping': false,
      'override-destination': false,
      'sniff': {
        'HTTP': {
          'ports': ['80', '8080'],
        },
        'TLS': {
          'ports': ['443', '8443'],
        },
        'QUIC': {
          'ports': ['443', '8443'],
        },
      },
    },
  'tun': {
    'enable': false,
    'device': routingTunName,
    'stack': 'mixed',
    'auto-route': true,
    'strict-route': strictRoute,
    'auto-detect-interface': true,
    'dns-hijack': ['any:53', 'tcp://any:53'],
    'mtu': mtu,
    'route-exclude-address': [
      '${endpointAddress.address}/${endpointAddress.type == InternetAddressType.IPv4 ? 32 : 128}',
    ],
  },
  'dns': {
    'enable': true,
    'ipv6': true,
    'enhanced-mode': 'fake-ip',
    'fake-ip-range': '198.19.0.1/16',
    'nameserver': [
      if (fallback == RoutingAction.direct) ...[
        'udp://1.1.1.1#DIRECT',
        'udp://9.9.9.9#DIRECT',
      ] else
        for (final ip in dns) '${Uri(scheme: 'udp', host: ip)}#Relink',
    ],
  },
  'proxies': [proxy],
  'rules': buildRoutingRules(rules, fallback: fallback),
};
