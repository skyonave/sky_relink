import '../localization/relink_strings.dart';

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'profile.dart';

const relinkMediaType = 'application/vnd.sky-ui.relink-v1+json';

typedef ProfileLoader = Future<List<Profile>> Function(
  String input, {
  Future<String> Function()? installationId,
});

Future<List<Profile>> importProfiles(
  String input, {
  Future<String> Function()? installationId,
}) async {
  final text = input.trim();
  if (text.startsWith('[Interface]')) {
    final endpoint = RegExp(
      r'^Endpoint\s*=\s*(\S+)\s*$',
      multiLine: true,
      caseSensitive: false,
    ).firstMatch(text)?.group(1);
    if (endpoint == null) throw const FormatException('Missing endpoint');
    return [
      Profile(
        'local-awg:${sha256.convert(utf8.encode(text.replaceAll('\r\n', '\n')))}',
        'AmneziaWG',
        'AmneziaWG 3.1',
        endpoint,
        protocolId: 'amneziawg',
        configuration: text,
      ),
    ];
  }
  final uri = Uri.tryParse(text);
  if (uri?.scheme == 'vless') return [_vlessProfile(uri!)];
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.hasQuery ||
      !RegExp(r'^/s/[A-Za-z0-9_-]{43}$').hasMatch(uri.path)) {
    throw const FormatException(
      'Expected a Sky UI subscription or an AmneziaWG configuration',
    );
  }
  if (installationId == null) {
    throw ProfileImportError(tr(TextId.deviceIdSaveFailed));
  }
  final installation = await installationId();
  final hostname = Platform.localHostname;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client
        .postUrl(uri)
        .timeout(const Duration(seconds: 12));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, relinkMediaType);
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'installation': installation,
        'name':
            'Sky Relink · ${hostname.length > 64 ? hostname.substring(0, 64) : hostname}',
      }),
    );
    final response = await request.close().timeout(const Duration(seconds: 90));
    if (response.statusCode == 405 || response.statusCode == 401) {
      throw ProfileImportError(tr(TextId.subscriptionVersionRequired));
    }
    if (response.statusCode == 404)
      throw ProfileImportError(tr(TextId.subscriptionNotFound));
    if (response.statusCode != 200) {
      throw ProfileImportError(
        tr(TextId.subscriptionHttpError, [response.statusCode]),
      );
    }
    if (response.headers.contentType?.mimeType != relinkMediaType) {
      throw ProfileImportError(tr(TextId.subscriptionRelinkRequired));
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const FormatException('Subscription too large');
      }
      bytes.addAll(chunk);
    }
    return decodeSubscription(
      utf8.decode(bytes),
      subscriptionUrl: uri.toString(),
      source: (
        id: sha256.convert(utf8.encode(uri.toString())).toString(),
        host: uri.authority,
      ),
    );
  } finally {
    client.close(force: true);
  }
}

Profile _vlessProfile(Uri uri) {
  const invalid = FormatException('Invalid or unsupported VLESS link');
  if (uri.host.isEmpty ||
      !uri.hasPort ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.path.isNotEmpty ||
      !RegExp(r'^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')
          .hasMatch(uri.userInfo))
    throw invalid;
  final q = uri.queryParameters;
  final transport = switch (q['type'] ?? 'tcp') {
    'tcp' => 'TCP',
    'ws' => 'WebSocket',
    'grpc' => 'gRPC',
    'xhttp' => 'XHTTP',
    _ => throw invalid,
  };
  final security = switch (q['security'] ?? 'none') {
    'none' => 'None',
    'reality' => 'REALITY',
    'tls' => 'TLS',
    _ => throw invalid,
  };
  final allowed = {
    'type',
    'security',
    'encryption',
    'flow',
    if (security != 'None') ...{'sni', 'fp', 'alpn'},
    if (security == 'REALITY') ...{'pbk', 'sid'},
    if (transport == 'WebSocket' || transport == 'XHTTP') ...{'path', 'host'},
    if (transport == 'gRPC') 'serviceName',
    if (transport == 'XHTTP') 'mode',
  };
  if (uri.queryParametersAll.entries.any(
        (e) => !allowed.contains(e.key) || e.value.length != 1,
      ) ||
      (q['encryption'] ?? 'none') != 'none' ||
      !{'', 'xtls-rprx-vision'}.contains(q['flow'] ?? '') ||
      (transport == 'gRPC' && (q['serviceName'] ?? '').isEmpty) ||
      (security == 'REALITY' &&
          ((q['pbk'] ?? '').isEmpty || (q['sni'] ?? '').isEmpty)))
    throw invalid;
  return Profile(
    'local-vless:${sha256.convert(utf8.encode(uri.removeFragment().toString()))}',
    uri.fragment.isEmpty ? uri.host : Uri.decodeComponent(uri.fragment),
    'VLESS',
    Uri(scheme: 'tcp', host: uri.host, port: uri.port).authority,
    protocolId: 'vless',
    settings: {
      'transport': transport,
      'security': security,
      if ((q['flow'] ?? '').isNotEmpty) 'flow': q['flow']!,
      if (security != 'None')
        'serverName': (q['sni'] ?? '').isEmpty ? uri.host : q['sni']!,
      if (q['fp'] != null) 'clientFingerprint': q['fp']!,
      if (q['alpn'] != null) 'clientAlpn': q['alpn']!.split(',').join('\n'),
      if (transport == 'WebSocket') 'websocketPath': q['path'] ?? '/',
      if (transport == 'WebSocket' && q['host'] != null)
        'websocketHost': q['host']!,
      if (transport == 'gRPC') 'grpcServiceName': q['serviceName']!,
      if (transport == 'XHTTP')
        'xhttpOptions': jsonEncode({
          'path': q['path'] ?? '/',
          'mode': q['mode'] ?? 'auto',
          if (q['host'] != null) 'host': q['host'],
        }),
    },
    credentials: {
      'uuid': uri.userInfo,
      if (security == 'REALITY') ...{
        'publicKey': q['pbk']!,
        'shortId': q['sid'] ?? '',
      },
    },
  );
}

final class ProfileImportError implements Exception {
  const ProfileImportError(this.message);
  final String message;
}

List<Profile> decodeSubscription(
  String text, {
  SubscriptionSource? source,
  String? subscriptionUrl,
}) {
  final body = jsonDecode(text);
  if (body is! Map<String, dynamic> ||
      body['version'] != 1 ||
      body['profiles'] is! List ||
      (body['profiles'] as List).isEmpty) {
    throw const FormatException('Unsupported subscription');
  }
  final ids = <String>{};
  return [
    for (final item in body['profiles'] as List)
      _decodeProfile(item, ids, source, subscriptionUrl),
  ];
}

Profile _decodeProfile(
  Object? value,
  Set<String> ids,
  SubscriptionSource? source,
  String? subscriptionUrl,
) {
  if (value is! Map<String, dynamic> ||
      value['id'] is! String ||
      value['name'] is! String ||
      value['protocol'] is! String ||
      value['server'] is! String ||
      value['port'] is! int ||
      !ids.add(value['id'] as String)) {
    throw const FormatException('Invalid profile');
  }
  final protocol = value['protocol'] as String;
  final server = value['server'] as String;
  final port = value['port'] as int;
  if (server.isEmpty || port < 1 || port > 65535) {
    throw const FormatException('Invalid endpoint');
  }
  final endpoint = Uri(scheme: 'udp', host: server, port: port).authority;
  return Profile(
    source == null
        ? value['id'] as String
        : 'subscription:${source.id}:${value['id']}',
    value['name'] as String,
    switch (protocol) {
      'amneziawg' => 'AmneziaWG 3.1',
      'vless' => 'VLESS',
      'naive' => 'NaiveProxy',
      'hysteria2' => 'Hysteria 2',
      'shadowsocks' => 'Shadowsocks',
      'tuic' => 'TUIC v5',
      'mieru' => 'Mieru',
      'trusttunnel' => 'TrustTunnel',
      _ => protocol,
    },
    endpoint,
    protocolId: protocol,
    subscription: source,
    subscriptionUrl: subscriptionUrl,
    configuration: value['configuration'] as String?,
    settings: Map<String, String>.unmodifiable(value['settings'] as Map? ?? {}),
    credentials: Map<String, String>.unmodifiable(
      value['credentials'] as Map? ?? {},
    ),
  );
}
