import 'dart:convert';
import 'dart:io';

import '../../connection/tunnel_runtime.dart';
import '../../profiles/profile.dart';

const proxyProtocols = {
  'vless',
  'naive',
  'hysteria2',
  'shadowsocks',
  'tuic',
  'mieru',
  'trusttunnel',
};

bool supportsProxyProfile(Profile? profile) =>
    profile != null && proxyProtocols.contains(profile.protocolId);

({String host, int port}) profileEndpoint(Profile profile) {
  final uri = Uri.tryParse('relink://${profile.endpoint}');
  if (uri == null ||
      uri.host.isEmpty ||
      !uri.hasPort ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path.isNotEmpty) {
    throw const TunnelError('Некорректный адрес подключения.');
  }
  return (host: uri.host, port: uri.port);
}

String _required(
  Map<String, String> values,
  String key, {
  bool allowEmpty = false,
}) {
  final value = values[key];
  if (value == null || (!allowEmpty && value.isEmpty)) {
    throw TunnelError(
      'В профиле отсутствует параметр $key. Обновите подписку.',
    );
  }
  return value;
}

const _optionKeys = {
  'hysteria2': {
    'obfs',
    'obfs-password',
    'obfs-min-packet-size',
    'obfs-max-packet-size',
    'alpn',
    'up',
    'down',
    'cwnd',
    'bbr-profile',
    'udp-mtu',
    'initial-stream-receive-window',
    'max-stream-receive-window',
    'initial-connection-receive-window',
    'max-connection-receive-window',
  },
  'tuic': {
    'congestion-controller',
    'alpn',
    'max-udp-relay-packet-size',
    'max-datagram-frame-size',
    'cwnd',
    'bbr-profile',
  },
  'mieru': {'traffic-pattern'},
  'trusttunnel': {'congestion-controller', 'cwnd', 'bbr-profile'},
};

Map<String, Object?> buildProxyOutbound(
  Profile profile, {
  InternetAddress? serverAddress,
  int? naiveSocksPort,
  String? naiveSocksUsername,
  String? naiveSocksPassword,
}) {
  if (!supportsProxyProfile(profile)) {
    throw const TunnelError('Этот протокол пока не поддерживается.');
  }
  final endpoint = profileEndpoint(profile);
  final id = profile.protocolId!, s = profile.settings, k = profile.credentials;
  if (id == 'naive') {
    if (naiveSocksPort == null ||
        naiveSocksUsername == null ||
        naiveSocksPassword == null) {
      throw const TunnelError('Не подготовлен компонент NaiveProxy.');
    }
    return {
      'name': 'Relink',
      'type': 'socks5',
      'server': '127.0.0.1',
      'port': naiveSocksPort,
      'username': naiveSocksUsername,
      'password': naiveSocksPassword,
      'udp': true,
    };
  }
  final out = <String, Object?>{
    'name': 'Relink',
    'type': id == 'shadowsocks' ? 'ss' : id,
    'server': serverAddress?.address ?? endpoint.host,
    'port': endpoint.port,
  };
  if (s['protocolOptions'] case final source?) {
    final options = jsonDecode(source) as Map<String, dynamic>;
    final allowed = _optionKeys[id] ?? const <String>{};
    for (final key in options.keys) {
      if (!allowed.contains(key)) {
        throw TunnelError(
          'Параметр $key протокола ${profile.protocol} не поддерживается этой версией Relink.',
        );
      }
    }
    out.addAll(options);
  }
  switch (id) {
    case 'vless':
      final transport = _required(s, 'transport');
      final network = switch (transport) {
        'TCP' => 'tcp',
        'WebSocket' => 'ws',
        'gRPC' => 'grpc',
        'XHTTP' => 'xhttp',
        _ => throw TunnelError('Транспорт $transport не поддерживается.'),
      };
      out.addAll({
        'uuid': _required(k, 'uuid'),
        'network': network,
        'udp': true,
        'packet-encoding': 'xudp',
        if (s['flow'] != null && s['flow'] != 'None') 'flow': s['flow'],
      });
      if (network == 'ws') {
        out['ws-opts'] = {
          'path': _required(s, 'websocketPath'),
          if (s['websocketHost']?.isNotEmpty == true)
            'headers': {'Host': s['websocketHost']},
        };
      }
      if (network == 'grpc')
        out['grpc-opts'] = {
          'grpc-service-name': _required(s, 'grpcServiceName'),
        };
      if (network == 'xhttp')
        out['xhttp-opts'] = jsonDecode(_required(s, 'xhttpOptions')) as Map;
    case 'shadowsocks':
      out.addAll({
        'cipher': _required(s, 'cipher'),
        'password': _required(k, 'password'),
        'udp': s['udp'] != 'false',
      });
    case 'hysteria2':
      out.addAll({'password': _required(k, 'password'), 'udp': true});
    case 'tuic':
      out.addAll({
        'uuid': _required(k, 'uuid'),
        'password': _required(k, 'password'),
      });
    case 'mieru':
      out.addAll({
        'username': _required(k, 'username'),
        'password': _required(k, 'password'),
        'transport': _required(s, 'transport'),
        'udp': true,
      });
    case 'trusttunnel':
      out.addAll({
        'username': _required(k, 'username'),
        'password': _required(k, 'password'),
        'udp': true,
        'quic': _required(s, 'transport') != 'TCP',
      });
  }
  final security = _required(s, 'security');
  if (security == 'TLS' || security == 'REALITY') {
    out[id == 'vless' ? 'servername' : 'sni'] = _required(s, 'serverName');
    if (id == 'vless') {
      out['tls'] = true;
      out['client-fingerprint'] = s['clientFingerprint'] ?? 'chrome';
    }
    if (k['fingerprint'] case final fingerprint?)
      out['fingerprint'] = fingerprint;
    if (s['clientAlpn']?.isNotEmpty == true) {
      out['alpn'] = s['clientAlpn']!
          .split('\n')
          .where((entry) => entry.isNotEmpty)
          .toList();
    }
    if (security == 'REALITY') {
      if (id != 'vless')
        throw const TunnelError('REALITY поддерживается для VLESS.');
      out['reality-opts'] = {
        'public-key': _required(k, 'publicKey'),
        'short-id': _required(k, 'shortId', allowEmpty: true),
        if (s['realityMlkem'] == 'true') 'support-x25519mlkem768': true,
      };
    }
  } else if (security != 'Built-in' && security != 'None') {
    throw TunnelError('Маскировка $security не поддерживается.');
  }
  return out;
}

Map<String, Object?> buildNaiveTransport(
  Profile profile,
  InternetAddress serverAddress, {
  required int socksPort,
  required String socksUsername,
  required String socksPassword,
}) {
  final endpoint = profileEndpoint(profile);
  final s = profile.settings, k = profile.credentials;
  final transport = _required(s, 'transport');
  if (profile.protocolId != 'naive' ||
      !{'HTTP/2', 'HTTP/3'}.contains(transport) ||
      s['security'] != 'TLS') {
    throw const TunnelError('Некорректная конфигурация NaiveProxy.');
  }
  return {
    'log': {'level': 'warn', 'timestamp': true},
    'inbounds': [
      {
        'type': 'socks',
        'listen': '127.0.0.1',
        'listen_port': socksPort,
        'users': [
          {'username': socksUsername, 'password': socksPassword},
        ],
      },
    ],
    'outbounds': [
      {
        'type': 'naive',
        'tag': 'Relink',
        'server': serverAddress.address,
        'server_port': endpoint.port,
        'username': _required(k, 'username'),
        'password': _required(k, 'password'),
        'udp_over_tcp': true,
        'quic': transport == 'HTTP/3',
        if (transport == 'HTTP/3')
          'quic_congestion_control': s['naiveCongestionControl'] ?? 'bbr',
        'tls': {
          'enabled': true,
          'server_name': _required(s, 'serverName'),
          if (s['tlsCertificate']?.isNotEmpty == true)
            'certificate': [s['tlsCertificate']],
        },
      },
    ],
    'route': {'final': 'Relink'},
  };
}
