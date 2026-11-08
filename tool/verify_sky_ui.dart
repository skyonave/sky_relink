import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sky_relink/src/platform/windows/outbound_configuration.dart';
import 'package:sky_relink/src/platform/windows/routing_configuration.dart';
import 'package:sky_relink/src/profiles/profile_import.dart';

Future<int> freePort() async {
  for (var attempt = 0; attempt < 100; attempt++) {
    final port = 20000 + Random.secure().nextInt(24000);
    ServerSocket? tcp;
    RawDatagramSocket? udp;
    try {
      tcp = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      udp = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
        reuseAddress: false,
        reusePort: false,
      );
      return port;
    } on SocketException {
      continue;
    } finally {
      udp?.close();
      await tcp?.close();
    }
  }
  throw StateError('No loopback fixture port available');
}

Object? canonical(Object? value) => switch (value) {
  final Map map => {
    for (final key in map.keys.map((key) => key as String).toList()..sort())
      key: canonical(map[key]),
  },
  final List list => list.map(canonical).toList(),
  _ => value,
};

final class BufferedSocket {
  BufferedSocket(this.socket) : _input = StreamIterator(socket);
  final Socket socket;
  final StreamIterator<List<int>> _input;
  final _pending = <int>[];

  Future<List<int>> read(int count) async {
    while (_pending.length < count) {
      if (!await _input.moveNext().timeout(const Duration(seconds: 8))) {
        throw StateError('Unexpected SOCKS EOF');
      }
      _pending.addAll(_input.current);
    }
    final bytes = _pending.sublist(0, count);
    _pending.removeRange(0, count);
    return bytes;
  }

  Future<void> negotiate(int command, int port) async {
    socket.add([5, 1, 0]);
    await socket.flush();
    final greeting = await read(2);
    if (greeting[0] != 5 || greeting[1] != 0)
      throw StateError('SOCKS negotiation failed');
    socket.add([5, command, 0, 1, 127, 0, 0, 1, port >> 8, port & 255]);
    await socket.flush();
  }

  Future<int> reply() async {
    final reply = await read(4);
    if (reply[0] != 5 || reply[1] != 0)
      throw StateError('SOCKS request failed: ${reply[1]}');
    final addressSize = switch (reply[3]) {
      1 => 4,
      4 => 16,
      3 => (await read(1)).single,
      _ => throw StateError('Invalid SOCKS address'),
    };
    await read(addressSize);
    final port = await read(2);
    return port[0] * 256 + port[1];
  }

  Future<void> close() async {
    socket.destroy();
    await _input.cancel();
  }
}

Future<void> verifyTcp(int socksPort, int httpPort) async {
  final socket = BufferedSocket(
    await Socket.connect(InternetAddress.loopbackIPv4, socksPort),
  );
  try {
    await socket.negotiate(1, httpPort);
    await socket.reply();
    socket.socket.add(
      ascii.encode(
        'GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n',
      ),
    );
    await socket.socket.flush();
    final received = <int>[];
    while (received.length < 8192) {
      received.addAll(await socket.read(1));
      if (ascii
          .decode(received, allowInvalid: true)
          .contains('sky-relink-fixture'))
        return;
    }
    throw StateError('HTTP payload was not received through the proxy');
  } finally {
    await socket.close();
  }
}

Future<void> verifyUdp(int socksPort, int echoPort) async {
  final control = BufferedSocket(
    await Socket.connect(InternetAddress.loopbackIPv4, socksPort),
  );
  final socket = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final confirmed = Completer<void>();
  final payload = ascii.encode('relink-fixture-datagram');
  final subscription = socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final packet = socket.receive()?.data;
    if (packet != null &&
        packet.length >= payload.length &&
        ascii.decode(
              packet.sublist(packet.length - payload.length),
              allowInvalid: true,
            ) ==
            'relink-fixture-datagram' &&
        !confirmed.isCompleted)
      confirmed.complete();
  });
  try {
    await control.negotiate(3, 0);
    final relayPort = await control.reply();
    socket.send(
      [0, 0, 0, 1, 127, 0, 0, 1, echoPort >> 8, echoPort & 255, ...payload],
      InternetAddress.loopbackIPv4,
      relayPort,
    );
    await confirmed.future.timeout(const Duration(seconds: 8));
  } finally {
    await subscription.cancel();
    socket.close();
    await control.close();
  }
}

Future<void> main(List<String> args) async {
  if (args.length < 3)
    throw ArgumentError(
      'Usage: verify_sky_ui.dart <contract.json> <mihomo> <sing-box> [case-filter]',
    );
  final contractFile = File(args[0]).absolute;
  final contract = jsonDecode(await contractFile.readAsString()) as Map;
  final fixture = contractFile.parent;
  final context = SecurityContext()
    ..useCertificateChain('${fixture.path}/cert.pem')
    ..usePrivateKey('${fixture.path}/key.pem')
    ..setAlpnProtocols(['h2', 'http/1.1'], true);
  final target = await SecureServerSocket.bind(
    InternetAddress.loopbackIPv4,
    contract['realityTargetPort'] as int,
    context,
  );
  final targetSockets = <SecureSocket>{};
  target.listen((socket) {
    targetSockets.add(socket);
    socket.listen(
      (_) {},
      onError: (_) {},
      onDone: () {
        targetSockets.remove(socket);
        socket.destroy();
      },
    );
  }, onError: (_) {});
  final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  http.listen((request) async {
    request.response.write('sky-relink-fixture');
    await request.response.close();
  });
  final udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  udp.listen((event) {
    if (event == RawSocketEvent.read) {
      final packet = udp.receive();
      if (packet != null) udp.send(packet.data, packet.address, packet.port);
    }
  });
  final results = <Map<String, Object?>>[];
  try {
    for (final item in contract['cases'] as List) {
      final entry = item as Map;
      final id = entry['id'] as String;
      if (args.length > 3 && !RegExp(args[3]).hasMatch(id)) continue;
      final processes = <Process>[];
      final output = <String>[];
      Future<Process> start(
        String executable,
        List<String> arguments, [
        Map<String, Object?>? config,
      ]) async {
        if (config != null &&
            Platform.environment['RELINK_MATRIX_DEBUG'] == '1') {
          config['log'] = {'level': 'debug', 'timestamp': true};
        }
        final process = await Process.start(executable, arguments);
        processes.add(process);
        void collect(String line) {
          if (output.length >= 40) output.removeAt(0);
          output.add(line);
        }

        unawaited(
          utf8.decoder
              .bind(process.stdout)
              .transform(const LineSplitter())
              .forEach(collect),
        );
        unawaited(
          utf8.decoder
              .bind(process.stderr)
              .transform(const LineSplitter())
              .forEach(collect),
        );
        if (config != null) {
          process.stdin.write(jsonEncode(config));
          await process.stdin.close();
        }
        return process;
      }

      var step = 'configuration';
      try {
        final profile = decodeSubscription(
          jsonEncode({
            'version': 1,
            'profiles': [entry['profile']],
          }),
        ).single;
        final core = entry['core'];
        final server = entry['binary'] as String;
        final serverFile = entry['serverFile'] as String;
        await start(server, switch (core) {
          'mihomo' => ['-d', fixture.path, '-f', serverFile],
          'sing-box' => ['run', '-D', fixture.path, '-c', serverFile],
          _ => ['run', '-c', serverFile],
        });
        final socksPort = await freePort();
        int? naivePort;
        if (profile.protocolId == 'naive') {
          naivePort = await freePort();
          await start(
            args[2],
            ['run', '-D', fixture.path, '-c', 'stdin'],
            buildNaiveTransport(
              profile,
              InternetAddress.loopbackIPv4,
              socksPort: naivePort,
              socksUsername: 'fixture',
              socksPassword: 'fixture-local-only',
            ),
          );
        } else {
          final actual = buildProxyOutbound(profile);
          final expected = Map<String, Object?>.from(
            entry['expectedMihomo'] as Map,
          )..['name'] = 'Relink';
          if (jsonEncode(canonical(actual)) !=
              jsonEncode(canonical(expected))) {
            throw StateError(
              'Client output differs from the real Sky UI exporter',
            );
          }
        }
        final config = buildProfileRoutingConfiguration(
          profile,
          InternetAddress.loopbackIPv4,
          [],
          controllerPort: await freePort(),
          controllerSecret: 'isolated-fixture',
          naiveSocksPort: naivePort,
          naiveSocksUsername: 'fixture',
          naiveSocksPassword: 'fixture-local-only',
        );
        config['mixed-port'] = socksPort;
        config['log-level'] = 'warning';
        final path = '${fixture.path}/$id-relink.json';
        await File(path).writeAsString(jsonEncode(config));
        await start(args[1], ['-d', fixture.path, '-f', path]);
        var ready = false;
        for (var attempt = 0; attempt < 40; attempt++) {
          try {
            final socket = await Socket.connect(
              InternetAddress.loopbackIPv4,
              socksPort,
              timeout: const Duration(milliseconds: 100),
            );
            socket.destroy();
            ready = true;
            break;
          } on SocketException {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        if (!ready) throw StateError('Local client did not become ready');
        step = 'TCP';
        await verifyTcp(socksPort, http.port);
        step = 'UDP';
        if (profile.settings['udp'] != 'false')
          await verifyUdp(socksPort, udp.port);
        results.add({'id': id, 'pass': true});
        stdout.writeln('$id: TCP/UDP PASS');
      } catch (error) {
        results.add({'id': id, 'pass': false, 'error': error.toString()});
        stderr.writeln('$id: $step FAIL $error');
        for (final line in output)
          stderr.writeln(
            line.replaceAll(
              RegExp(r'[A-Za-z0-9+/_-]{40,}={0,2}'),
              '[redacted]',
            ),
          );
      } finally {
        for (final process in processes.reversed) {
          process.kill();
          await process.exitCode.timeout(
            const Duration(seconds: 3),
            onTimeout: () {
              process.kill();
              return -1;
            },
          );
        }
      }
    }
  } finally {
    await http.close(force: true);
    udp.close();
    for (final socket in targetSockets) {
      socket.destroy();
    }
    await target.close();
  }
  await File('${fixture.path}/relink-results.json')
      .writeAsString(jsonEncode(results));
  final passed = results.where((item) => item['pass'] == true).length;
  stdout.writeln(
    '$passed/${results.length} Sky UI cases passed real TCP/UDP traffic.',
  );
  if (passed != results.length) exitCode = 1;
}
