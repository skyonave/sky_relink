import 'dart:io';

const _interfaceKeys = {
  'PrivateKey',
  'Address',
  'DNS',
  'MTU',
  'HeaderProtectionKey',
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
  'ContentPaddingAddition',
  'RandomTrailers',
  'DisableCookies',
  'RekeyAfterTime',
  'RekeyTimeout',
  'RejectAfterTime',
  'KeepaliveTimeout',
  'MaxHandshakeAttempts',
};
const _peerKeys = {
  'PublicKey',
  'PresharedKey',
  'Endpoint',
  'AllowedIPs',
  'PersistentKeepalive',
};

Map<String, Map<String, String>> parseAwgConfiguration(String source) {
  if (source.length > 32768)
    throw const FormatException('Configuration too large');
  final sections = <String, Map<String, String>>{};
  Map<String, String>? current;
  for (final original in source.split('\n')) {
    final line = original.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line == '[Interface]' || line == '[Peer]') {
      if (sections.containsKey(line))
        throw const FormatException('Duplicate section');
      current = sections[line] = {};
      continue;
    }
    final index = line.indexOf('=');
    if (index < 1 || current == null)
      throw const FormatException('Invalid configuration');
    final key = line.substring(0, index).trim();
    final value = line.substring(index + 1).trim();
    final allowed = identical(current, sections['[Interface]'])
        ? _interfaceKeys
        : _peerKeys;
    if (!allowed.contains(key) ||
        current.containsKey(key) ||
        value.isEmpty ||
        value.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        value.contains('#')) {
      throw const FormatException('Unsupported configuration field');
    }
    current[key] = value;
  }
  final interface = sections['[Interface]'];
  final peer = sections['[Peer]'];
  if (interface == null ||
      peer == null ||
      !{
        'PrivateKey',
        'Address',
        'DNS',
        'HeaderProtectionKey',
      }.every(interface.containsKey) ||
      !{'PublicKey', 'Endpoint'}.every(peer.containsKey) ||
      !interface['DNS']!
          .split(',')
          .every((entry) => InternetAddress.tryParse(entry.trim()) != null)) {
    throw const FormatException('Incomplete AmneziaWG 3.1 configuration');
  }
  return sections;
}

String fullTunnelConfiguration(String source) {
  final sections = parseAwgConfiguration(source);
  sections['[Peer]']!['AllowedIPs'] = '0.0.0.0/0, ::/0';
  return [
    for (final entry in sections.entries) ...[
      entry.key,
      for (final field in entry.value.entries) '${field.key} = ${field.value}',
      '',
    ],
  ].join('\n');
}
