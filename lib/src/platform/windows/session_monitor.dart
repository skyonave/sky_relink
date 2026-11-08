import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../sessions/session.dart';

String get _workerPath {
  final directory = File(Platform.resolvedExecutable).parent.path;
  return '$directory\\relink_awg_worker.exe';
}

Future<List<String>> readWindowsUserProcesses() async {
  final process = await Process.start(_workerPath, ['--user-processes']);
  final output = const Utf8Decoder(allowMalformed: true)
      .bind(process.stdout)
      .join();
  final errors = process.stderr.drain<void>();
  try {
    if (await process.exitCode.timeout(const Duration(seconds: 5)) != 0) {
      throw StateError('Windows user process list unavailable');
    }
    final paths = <String, String>{};
    for (final path in const LineSplitter().convert(await output)) {
      final normalized = normalizeProcess(path);
      if (normalized.endsWith('.exe')) paths[normalized] = path;
    }
    return paths.values.toList()..sort((a, b) {
      final first = normalizeProcess(a).split('\\').last;
      final second = normalizeProcess(b).split('\\').last;
      final byName = first.compareTo(second);
      return byName == 0 ? a.compareTo(b) : byName;
    });
  } finally {
    process.kill();
    await errors;
  }
}

Future<List<NetworkSession>> readWindowsSessions() async {
  final process = await Process.start(_workerPath, ['--sessions']);
  final output = const Utf8Decoder(allowMalformed: true)
      .bind(process.stdout)
      .join();
  final errors = process.stderr.drain<void>();
  try {
    if (await process.exitCode.timeout(const Duration(seconds: 8)) != 0) {
      throw StateError('Windows TCP capture unavailable');
    }
    return parseWindowsSessions(await output);
  } finally {
    process.kill();
    await errors;
  }
}

Stream<List<NetworkSession>> watchWindowsUdpSessions() async* {
  final process = await Process.start(_workerPath, ['--udp-events']);
  final errors = process.stderr.drain<void>();
  final lines = const Utf8Decoder(allowMalformed: true)
      .bind(process.stdout)
      .transform(const LineSplitter())
      .timeout(const Duration(seconds: 5));
  try {
    var batch = StringBuffer();
    var count = 0;
    await for (final line in lines) {
      if (line == '.') {
        yield parseWindowsSessions(
          batch.toString(),
          protocol: SessionProtocol.udp,
        );
        batch = StringBuffer();
        count = 0;
      } else if (count++ < 2048) {
        batch.writeln(line);
      }
    }
    if (await process.exitCode == 2) throw const UdpMonitorPermission();
    throw StateError('Windows UDP capture ended');
  } finally {
    try {
      await process.stdin.close().timeout(const Duration(seconds: 2));
      await process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      process.kill();
    } on IOException {
      process.kill();
    }
    await errors;
  }
}

final class UdpMonitorPermission implements Exception {
  const UdpMonitorPermission();
}

List<NetworkSession> parseWindowsSessions(
  String data, {
  SessionProtocol protocol = SessionProtocol.tcp,
}) {
  final result = <NetworkSession>[];
  for (final line in const LineSplitter().convert(data)) {
    final fields = line.split('\t');
    final udp = protocol == SessionProtocol.udp;
    if (udp ? fields.length != 9 : fields.length != 6 && fields.length != 7)
      continue;
    final pid = int.tryParse(fields[0]);
    final local = int.tryParse(fields[2]);
    final remote = int.tryParse(fields[4]);
    if (pid == null ||
        pid <= 0 ||
        local == null ||
        local < 1 ||
        local > 65535 ||
        remote == null ||
        remote < 1 ||
        remote > 65535 ||
        InternetAddress.tryParse(fields[1]) == null ||
        InternetAddress.tryParse(fields[3]) == null)
      continue;
    result.add(
      NetworkSession(
        pid: pid,
        localAddress: fields[1],
        localPort: local,
        remoteAddress: fields[3],
        remotePort: remote,
        processPath: fields[5],
        protocol: protocol,
        observedRoute: switch (fields.length > 6 ? fields[6] : null) {
          'direct' => SessionRoute.direct,
          'local' => SessionRoute.local,
          _ => SessionRoute.unknown,
        },
        sent: udp ? int.tryParse(fields[7]) : null,
        received: udp ? int.tryParse(fields[8]) : null,
      ),
    );
  }
  return result;
}
