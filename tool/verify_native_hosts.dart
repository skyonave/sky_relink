import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// Exercises the production lease/Job Object supervisor without enabling TUN.
Future<void> main(List<String> args) async {
  if (!Platform.isWindows || args.length != 3) {
    throw ArgumentError(
      'Usage: verify_native_hosts.dart <worker> <mihomo> <sing-box>',
    );
  }
  final directory = await Directory.systemTemp.createTemp(
    'relink-native-hosts-',
  );
  try {
    for (final singBox in [false, true]) {
      for (final killParent in [false, true]) {
        final reservation = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final port = reservation.port;
        await reservation.close();
        final config = singBox
            ? {
                'log': {'level': 'warn'},
                'inbounds': [
                  {
                    'type': 'socks',
                    'listen': '127.0.0.1',
                    'listen_port': port,
                    'users': [
                      {'username': 'fixture', 'password': 'fixture-local-only'},
                    ],
                  },
                ],
                'outbounds': [
                  {'type': 'direct'},
                ],
              }
            : {
                'mode': 'rule',
                'log-level': 'warning',
                'allow-lan': false,
                'socks-port': port,
                'proxies': <Object>[],
                'rules': ['MATCH,DIRECT'],
                'tun': {'enable': false},
              };
        final process = await Process.start(args[0], [
          singBox ? '--sing-box-host' : '--routing-host',
          args[singBox ? 2 : 1],
          directory.path,
        ]);
        final logs = <String>[];
        unawaited(utf8.decoder.bind(process.stdout).forEach(logs.add));
        unawaited(utf8.decoder.bind(process.stderr).forEach(logs.add));
        unawaited(
          process.stdin.done.then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {},
          ),
        );
        final data = utf8.encode(jsonEncode(config));
        process.stdin.add(
          (ByteData(
            4,
          )..setUint32(0, data.length, Endian.little)).buffer.asUint8List(),
        );
        process.stdin.add(data);
        await process.stdin.flush();
        try {
          var ready = false;
          for (var attempt = 0; attempt < 50; attempt++) {
            try {
              final socket = await Socket.connect(
                InternetAddress.loopbackIPv4,
                port,
                timeout: const Duration(milliseconds: 100),
              );
              socket.destroy();
              ready = true;
              break;
            } on SocketException {
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
          }
          if (!ready) throw StateError('Host did not start: ${logs.join()}');
          final clock = Stopwatch()..start();
          if (killParent) {
            process.kill();
          } else {
            await process.stdin.close();
          }
          await process.exitCode.timeout(const Duration(seconds: 3));
          var stopped = false;
          for (var attempt = 0; attempt < 20; attempt++) {
            try {
              final socket = await Socket.connect(
                InternetAddress.loopbackIPv4,
                port,
                timeout: const Duration(milliseconds: 100),
              );
              socket.destroy();
              await Future<void>.delayed(const Duration(milliseconds: 50));
            } on SocketException {
              stopped = true;
              break;
            }
          }
          if (!stopped) throw StateError('Child survived supervisor shutdown');
          stdout.writeln(
            '${singBox ? 'sing-box' : 'mihomo'} ${killParent ? 'crash' : 'lease'} cleanup PASS ${clock.elapsedMilliseconds} ms',
          );
        } finally {
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 3));
        }
      }
    }
  } finally {
    await directory.delete(recursive: true);
  }
}
