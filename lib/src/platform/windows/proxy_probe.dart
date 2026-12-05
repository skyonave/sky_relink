import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../connection/relink_log.dart';
import '../../connection/tunnel_runtime.dart';
import '../../localization/relink_strings.dart';

const _targets = [
  'https://connectivitycheck.gstatic.com/generate_204',
  'https://captive.apple.com/hotspot-detect.html',
];

// Ask the named outbound directly. A system HTTP request could pass via DIRECT.
Future<int> probeProxy({
  required HttpClient client,
  required Uri controller,
  required String secret,
  required void Function() requireActive,
  required void Function(RelinkLog) log,
  List<String> targets = _targets,
}) async {
  const timeout = Duration(seconds: 5);
  for (final target in targets) {
    requireActive();
    final host = Uri.parse(target).host;
    final uri = controller
        .resolve('/proxies/Relink/delay')
        .replace(
          queryParameters: {
            'url': target,
            'timeout': '${timeout.inMilliseconds}',
          },
        );
    late String reason;
    try {
      final response = await _request(
        client,
        uri,
        secret,
      ).timeout(timeout + const Duration(seconds: 1));
      requireActive();
      final status = response.status;
      if (status == HttpStatus.ok && response.delay > 0) {
        log(
          RelinkLog.now(
            LogSource.mihomo,
            LogLevel.info,
            tr(TextId.probeDetails, [host, response.delay]),
          ),
        );
        return response.delay;
      }
      if (status != HttpStatus.serviceUnavailable &&
          status != HttpStatus.gatewayTimeout) {
        throw TunnelError(
          status == HttpStatus.ok
              ? tr(TextId.probeInvalidResponse)
              : tr(TextId.engineRequestRejected, [status]),
        );
      }
      reason = status == HttpStatus.gatewayTimeout
          ? tr(TextId.probeTimeout)
          : tr(TextId.probeRejected);
    } on TimeoutException {
      reason = tr(TextId.probeTimeout);
    } on FormatException {
      throw TunnelError(tr(TextId.probeInvalidResponse));
    } on IOException {
      requireActive();
      throw TunnelError(tr(TextId.probeControllerLost));
    } on StateError {
      requireActive();
      rethrow;
    }
    requireActive();
    log(RelinkLog.now(LogSource.mihomo, LogLevel.warning, '$host · $reason'));
  }
  throw TunnelError(tr(TextId.probeAllFailed));
}

Future<({int status, int delay})> _request(
  HttpClient client,
  Uri uri,
  String secret,
) async {
  final request = await client.getUrl(uri);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    // Controller error bodies can contain credentials or opaque engine errors.
    await response.drain<void>();
    return (status: response.statusCode, delay: 0);
  }
  final body = jsonDecode(await utf8.decoder.bind(response).join());
  final delay = switch (body) {
    {'delay': final int value} => value,
    _ => 0,
  };
  return (status: response.statusCode, delay: delay);
}
