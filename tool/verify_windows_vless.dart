import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sky_relink/src/connection/relink_log.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/platform/windows/proxy_probe.dart';
import 'package:sky_relink/src/platform/windows/routing_configuration.dart';
import 'package:sky_relink/src/profiles/profile.dart';

Future<int> freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final p = s.port;
  await s.close();
  return p;
}

Future<void> ready(int port) async {
  for (var i = 0; i < 60; i++) {
    try {
      (await Socket.connect(
        '127.0.0.1',
        port,
        timeout: const Duration(milliseconds: 100),
      )).destroy();
      return;
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  throw StateError('Local fixture failed to start');
}

Future<void> main(List<String> args) async {
  final root = await Directory.systemTemp.createTemp('relink-vless-');
  final processes = <Process>[];
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var hits = 0;
  http.listen((r) async {
    hits++;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    r.response.statusCode = 204;
    await r.response.close();
  });
  Future<Process> launch(String binary, List<String> args, Map config) async {
    final p = await Process.start(binary, args, workingDirectory: root.path);
    processes.add(p);
    unawaited(p.stdout.drain<void>());
    unawaited(p.stderr.drain<void>());
    p.stdin.writeln(jsonEncode(config));
    await p.stdin.close();
    return p;
  }

  try {
    const uuid = 'aaccc3a5-07d3-488c-9028-beb6ebfa42ab';
    final ingress = await freePort();
    final server = await launch(
      '${args.single}/sing-box.exe',
      ['run', '-c', 'stdin'],
      {
        'inbounds': [
          {
            'type': 'vless',
            'listen': '127.0.0.1',
            'listen_port': ingress,
            'users': [
              {'uuid': uuid},
            ],
          },
        ],
        'outbounds': [
          {'type': 'direct'},
        ],
      },
    );
    await ready(ingress);
    final port = await freePort();
    final secret = base64Url.encode(
      List.generate(32, (_) => Random.secure().nextInt(256)),
    );
    final config = buildProfileRoutingConfiguration(
      Profile(
        'test',
        'Test',
        'VLESS',
        '127.0.0.1:$ingress',
        protocolId: 'vless',
        settings: const {'transport': 'TCP', 'security': 'None'},
        credentials: const {'uuid': uuid},
      ),
      InternetAddress.loopbackIPv4,
      [],
      controllerPort: port,
      controllerSecret: secret,
    );
    config.remove('tun');
    config.remove('dns');
    await launch('${args.single}/mihomo.exe', [
      '-d',
      root.path,
      '-f',
      '-',
    ], config);
    await ready(port);
    final logs = <RelinkLog>[];
    final good = 'http://127.0.0.1:${http.port}/test';
    Future<int> check(List<String> targets) => probeProxy(
      client: client,
      controller: Uri.parse('http://127.0.0.1:$port'),
      secret: secret,
      requireActive: () {},
      log: logs.add,
      targets: targets,
    );
    final ms = await check([
      'http://127.0.0.1:${await freePort()}/closed',
      good,
    ]);
    if (hits == 0 || logs.first.level != LogLevel.warning || ms <= 0)
      throw StateError('Fallback failed');
    stdout.writeln('PASS VLESS fallback, $hits requests, $ms ms');
    server.kill();
    await server.exitCode;
    final before = hits;
    try {
      await check([good]);
      throw StateError('Traffic bypassed VLESS');
    } on TunnelError {
      if (hits != before) rethrow;
      stdout.writeln('PASS stopped VLESS fails without DIRECT fallback');
    }
  } finally {
    client.close(force: true);
    await http.close(force: true);
    for (final p in processes.reversed) {
      p.kill();
      await p.exitCode;
    }
    await root.delete(recursive: true);
  }
}
