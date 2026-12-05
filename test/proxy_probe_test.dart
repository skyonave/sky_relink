import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/connection/relink_log.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/localization/relink_strings.dart';
import 'package:sky_relink/src/platform/windows/proxy_probe.dart';

void main() {
  late HttpServer server;
  late HttpClient client;
  final logs = <RelinkLog>[];
  final requests = <Uri>[];
  final responses = <(int, String)>[];

  setUp(() async {
    logs.clear();
    requests.clear();
    responses.clear();
    client = HttpClient()..findProxy = (_) => 'DIRECT';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      expect(request.headers.value('Authorization'), 'Bearer fixture');
      expect(request.uri.path, '/proxies/Relink/delay');
      expect(request.uri.queryParameters['timeout'], '5000');
      requests.add(Uri.parse(request.uri.queryParameters['url']!));
      final (status, body) = responses.removeAt(0);
      request.response.statusCode = status;
      request.response.write(body);
      await request.response.close();
    });
  });
  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  Future<int> check({void Function()? active}) => probeProxy(
    client: client,
    controller: Uri.parse('http://127.0.0.1:${server.port}'),
    secret: 'fixture',
    requireActive: active ?? () {},
    log: logs.add,
  );

  test('the first working site completes the check', () async {
    responses.add((200, '{"delay":42}'));
    expect(await check(), 42);
    expect(requests, hasLength(1));
    expect(logs.single.message, contains(requests.single.host));
  });
  test('a failed site does not prevent a second independent check', () async {
    responses.addAll([(503, 'private data'), (200, '{"delay":15}')]);
    expect(await check(), 15);
    expect(requests.map((u) => u.host).toSet(), hasLength(2));
    expect(logs.first.level, LogLevel.warning);
    expect(logs.first.message, contains('503'));
    expect(logs.first.message, isNot(contains('private data')));
  });
  test(
    'all failures retain per-site diagnostics without claiming server failure',
    () async {
      responses.addAll([(504, ''), (503, '')]);
      await expectLater(
        check(),
        throwsA(
          isA<TunnelError>().having(
            (e) => e.message,
            'message',
            tr(TextId.probeAllFailed),
          ),
        ),
      );
      expect(logs.first.message, contains(tr(TextId.probeTimeout)));
      expect(logs.last.message, contains(requests.last.host));
    },
  );
  test('controller errors are not retried as external failures', () async {
    responses.add((401, ''));
    await expectLater(
      check(),
      throwsA(
        isA<TunnelError>().having((e) => e.message, 'message', contains('401')),
      ),
    );
    expect(requests, hasLength(1));
  });
  test('empty or invalid delay cannot pass', () async {
    for (final body in [
      '{}',
      jsonEncode({'delay': 0}),
      'broken',
    ]) {
      responses.add((200, body));
      await expectLater(check(), throwsA(isA<TunnelError>()));
    }
  });
  test('cancellation prevents fallback', () async {
    responses.add((503, ''));
    await expectLater(
      check(
        active: () {
          if (requests.isNotEmpty) throw const TunnelError.cancelled();
        },
      ),
      throwsA(isA<TunnelError>().having((e) => e.cancelled, 'cancelled', true)),
    );
    expect(requests, hasLength(1));
  });
  test('error messages do not send log readers back to logs', () {
    for (final id in TextId.values) {
      expect(
        id.russian,
        isNot(
          matches(
            RegExp(
              r'(откройте|подробности в|проверьте) «?лог',
              caseSensitive: false,
            ),
          ),
        ),
      );
      expect(
        id.english,
        isNot(
          matches(RegExp(r'(open|see|check) logs\b', caseSensitive: false)),
        ),
      );
    }
  });
}
