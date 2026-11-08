import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../connection/relink_log.dart';
import '../../connection/tunnel_runtime.dart';
import '../../profiles/profile.dart';
import '../../routing/routing_rules.dart';
import '../../sessions/session.dart';
import 'routing_rule_store.dart';
import 'routing_configuration.dart';
import 'routing_settings_store.dart';
import 'outbound_configuration.dart';
import 'proxy_engine_store.dart';

const _requestTimeout = Duration(seconds: 3);

bool canRouteProfile(Profile? profile) =>
    Platform.isWindows &&
    (supportsProxyProfile(profile) ||
        profile?.protocolId == 'amneziawg' && profile?.configuration != null);

final class WindowsRoutingRuntime
    implements TunnelRuntime, RoutedSessionSource {
  WindowsRoutingRuntime(
    this._log, {
    required Profile profile,
    this.useRoutingRules = true,
  }) : _engines = ProxyEngineStore(naive: profile.protocolId == 'naive');

  final bool useRoutingRules;
  final ProxyEngineStore _engines;
  String get _host => _engines.worker;
  Process? _transportWorker;
  bool _transportExited = false;
  final _coreLogs = <RelinkLog>[];
  final _secrets = <String>{};
  final void Function(RelinkLog) _log;
  final _client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = _requestTimeout;
  Process? _worker;
  Uri? _origin;
  String? _secret;
  bool _cancelled = false, _running = false, _tunRequested = false;
  Future<void>? _stopping;
  bool _workerExited = false;
  TunnelTraffic _lastTraffic = const TunnelTraffic(0, 0);

  @override
  Future<EngineInstallState> installState() => _engines.installState();

  @override
  Future<void> install({InstallProgress? onProgress}) =>
      _engines.install(onProgress: onProgress);

  Future<RoutingAction> _start(Profile profile) async {
    _secrets.addAll(
      [
        ...profile.credentials.values,
        if (profile.settings['obfsPassword'] case final password?) password,
      ].where((value) => value.isNotEmpty),
    );
    await _engines.verify();
    final endpoint = profile.protocolId == 'amneziawg'
        ? Uri.parse(
            'udp://${RegExp(r'^Endpoint\s*=\s*(\S+)\s*$', multiLine: true).firstMatch(profile.configuration!)?.group(1)}',
          )
        : Uri(
            scheme: 'udp',
            host: profileEndpoint(profile).host,
            port: profileEndpoint(profile).port,
          );
    if (endpoint.host.isEmpty) throw const FormatException('Endpoint required');
    final ip =
        InternetAddress.tryParse(endpoint.host) ??
        (await InternetAddress.lookup(
          endpoint.host,
          type: InternetAddressType.IPv4,
        ).timeout(_requestTimeout)).first;
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null)
      throw const TunnelError('Не найдена папка данных Relink.');
    final directory = await Directory('$localAppData\\SkyRelink\\routing')
        .create(recursive: true);
    final routing = useRoutingRules
        ? await const RoutingRuleStore().load()
        : (rules: <RoutingRule>[], fallback: RoutingAction.tunnel);
    final bool strictRoute;
    try {
      strictRoute = await const RoutingSettingsStore().loadStrictRoute();
    } catch (_) {
      throw const TunnelError(
        'Не удалось прочитать настройку строгой маршрутизации. Проверьте «Настройки».',
      );
    }
    final port = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _origin = Uri.parse('http://127.0.0.1:${port.port}');
    await port.close();
    final random = Random.secure();
    final secret = base64Url.encode(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    _secret = secret;
    _secrets.add(secret);
    int? socksPort;
    String? socksUsername, socksPassword;
    if (profile.protocolId == 'naive') {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      socksPort = socket.port;
      await socket.close();
      socksUsername = 'relink';
      socksPassword = base64Url.encode(
        List<int>.generate(24, (_) => random.nextInt(256)),
      );
      _secrets.add(socksPassword);
      _transportWorker = await _launchCore(
        _engines.singBox,
        '--sing-box-host',
        directory.path,
        buildNaiveTransport(
          profile,
          ip,
          socksPort: socksPort,
          socksUsername: socksUsername,
          socksPassword: socksPassword,
        ),
        LogSource.singBox,
      );
      final transport = _transportWorker!;
      unawaited(transport.exitCode.then((_) => _transportExited = true));
      var ready = false;
      for (var attempt = 0; attempt < 30 && !_transportExited; attempt++) {
        _requireActive();
        try {
          final check = await Socket.connect(
            InternetAddress.loopbackIPv4,
            socksPort,
            timeout: const Duration(milliseconds: 100),
          );
          check.destroy();
          ready = true;
          break;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      if (!ready)
        throw const TunnelError(
          'Компонент NaiveProxy не запустился. Откройте «Логи».',
        );
    }
    _requireActive();
    final process = await _launchCore(
      _engines.mihomo,
      '--routing-host',
      directory.path,
      buildProfileRoutingConfiguration(
        profile,
        ip,
        routing.rules,
        fallback: routing.fallback,
        strictRoute: strictRoute,
        controllerPort: _origin!.port,
        controllerSecret: secret,
        naiveSocksPort: socksPort,
        naiveSocksUsername: socksUsername,
        naiveSocksPassword: socksPassword,
      ),
      LogSource.mihomo,
    );
    _worker = process;
    unawaited(process.exitCode.then((_) => _workerExited = true));
    for (var attempt = 0; attempt < 20 && !_workerExited; attempt++) {
      _requireActive();
      try {
        await _api('GET', '/version');
        return routing.fallback;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    throw const TunnelError('Движок правил не запустился.');
  }

  Future<Process> _launchCore(
    File executable,
    String operation,
    String directory,
    Map<String, Object?> configuration,
    LogSource source,
  ) async {
    final process = await Process.start(_host, [
      operation,
      executable.path,
      directory,
    ]);
    void collect(String message) {
      var sanitized = message
          .replaceAll(RegExp(r'\x1b\[[0-9;]*m'), '')
          .replaceAll(
            RegExp(
              r'(private[_ -]?key|preshared[_ -]?key|headerprotectionkey|secret)\s*[:=].*',
              caseSensitive: false,
            ),
            '[redacted]',
          )
          .replaceAll(RegExp(r'[A-Za-z0-9+/_-]{40,}={0,2}'), '[redacted]');
      for (final secret in _secrets) {
        sanitized = sanitized.replaceAll(secret, '[redacted]');
      }
      final lower = sanitized.toLowerCase();
      final level = lower.contains('error') || lower.contains('fatal')
          ? LogLevel.error
          : lower.contains('warn')
          ? LogLevel.warning
          : LogLevel.info;
      if (_coreLogs.length >= 160) _coreLogs.removeAt(0);
      _coreLogs.add(RelinkLog.now(source, level, sanitized));
    }

    final output = const Utf8Decoder(allowMalformed: true)
        .bind(process.stdout)
        .transform(const LineSplitter());
    final errors = const Utf8Decoder(allowMalformed: true)
        .bind(process.stderr)
        .transform(const LineSplitter());
    unawaited(output.forEach(collect));
    unawaited(errors.forEach(collect));
    final bytes = utf8.encode(jsonEncode(configuration));
    final length = ByteData(4)..setUint32(0, bytes.length, Endian.little);
    unawaited(
      process.stdin.done.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      ),
    );
    try {
      process.stdin.add(length.buffer.asUint8List());
      process.stdin.add(bytes);
      await process.stdin.flush();
      return process;
    } catch (_) {
      process.kill();
      await process.exitCode;
      rethrow;
    }
  }

  void _requireActive() {
    if (_cancelled) throw const TunnelError('Подключение отменено.');
  }

  Future<Object?> _api(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final uri = _origin!.resolve(path);
    final request = await _client.openUrl(method, uri).timeout(_requestTimeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_secret');
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(_requestTimeout);
    final text = await const Utf8Decoder()
        .bind(response.timeout(_requestTimeout))
        .join();
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw TunnelError(
        path.startsWith('/proxies/Relink/delay')
            ? 'Не удалось связаться с сервером. Подробности в «Логах».'
            : 'Движок подключения отклонил запрос (HTTP ${response.statusCode}).',
      );
    }
    return text.isEmpty ? null : jsonDecode(text);
  }

  Future<String> _tunStatus() async {
    final result = await Process.run(_host, [
      '--routing-tun-status',
    ]).timeout(_requestTimeout);
    if (result.exitCode != 0) {
      throw const TunnelError('Не удалось проверить адаптер Relink в Windows.');
    }
    return (result.stdout as String).trim();
  }

  Future<int?> _delay() async {
    final query = Uri(
      queryParameters: {
        'url': 'https://1.1.1.1/cdn-cgi/trace',
        'timeout': '2500',
      },
    );
    final result =
        await _api('GET', '/proxies/Relink/delay?${query.query}') as Map?;
    return result?['delay'] as int?;
  }

  @override
  Future<void> connect(Profile profile) async {
    try {
      final fallback = await _start(profile);
      if (fallback == RoutingAction.tunnel) await _delay();
      _requireActive();
      _tunRequested = true;
      await _api('PATCH', '/configs', {
        'tun': {'enable': true},
      });
      var status = 'starting';
      for (var attempt = 0; attempt < 15; attempt++) {
        _requireActive();
        if (_workerExited || _transportExited) {
          throw const TunnelError(
            'Движок маршрутизации остановился при запуске.',
          );
        }
        status = await _tunStatus();
        if (status == 'ready') {
          _running = true;
          _log(
            RelinkLog.now(
              LogSource.windows,
              LogLevel.info,
              useRoutingRules
                  ? 'Маршрутизация по приложениям включена'
                  : 'Туннель включён',
            ),
          );
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      _log(
        RelinkLog.now(
          LogSource.windows,
          LogLevel.error,
          'Relink TUN startup: $status',
        ),
      );
      throw const TunnelError(
        'Windows не подготовила адаптер и маршруты Relink.',
      );
    } catch (_) {
      await _stop();
      rethrow;
    }
  }

  @override
  Future<void> cancelConnect() async {
    _cancelled = true;
    await _stop();
  }

  @override
  Future<void> disconnect() => _stop();

  Future<void> _stop() async {
    if (_stopping case final active?) return active;
    final stop = _stopWorker();
    _stopping = stop;
    try {
      await stop;
    } finally {
      _stopping = null;
    }
  }

  Future<void> _stopWorker() async {
    _running = false;
    final worker = _worker;

    try {
      if (worker != null && _tunRequested) {
        try {
          await _api('PATCH', '/configs', {
            'tun': {'enable': false},
          });
        } catch (_) {
          // Closing the lease still stops the owned process tree.
        }
      }
      if (worker != null) await _stopProcess(worker);
    } finally {
      try {
        final transport = _transportWorker;
        if (transport != null) await _stopProcess(transport);
      } finally {
        _transportWorker = null;
        _worker = null;
        _origin = null;
        _secret = null;
        _tunRequested = false;
        _client.close(force: true);
      }
    }
  }

  Future<void> _stopProcess(Process process) async {
    try {
      await process.stdin.close().timeout(const Duration(seconds: 2));
      await process.exitCode.timeout(const Duration(seconds: 2));
    } catch (_) {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 2));
    }
  }

  @override
  Future<int?> check(Profile profile, {required bool connected}) async {
    if (connected) return _delay();
    try {
      await _start(profile);
      return await _delay();
    } finally {
      await _stop();
    }
  }

  Future<Map> _connections() async {
    if (!_running) return {};
    if (_workerExited || _transportExited)
      throw const TunnelError('Движок подключения остановился.');
    return await _api('GET', '/connections') as Map;
  }

  @override
  Future<TunnelTraffic> traffic() async {
    try {
      final value = await _connections();
      return _lastTraffic = TunnelTraffic(
        value['downloadTotal'] as int? ?? 0,
        value['uploadTotal'] as int? ?? 0,
      );
    } catch (_) {
      if (_workerExited || _transportExited) {
        throw const TunnelError('Движок маршрутизации остановился.');
      }
      return TunnelTraffic(
        _lastTraffic.received,
        _lastTraffic.sent,
        recovering: true,
      );
    }
  }

  @override
  Future<List<NetworkSession>> routedSessions() async {
    final value = await _connections();
    return decodeRoutedSessions(value['connections'] as List? ?? []);
  }

  @override
  Future<List<RelinkLog>> engineLogs() async => List.unmodifiable(_coreLogs);
}

List<NetworkSession> decodeRoutedSessions(List<dynamic> connections) => [
  for (final connection in connections)
    if (connection case {
      'metadata': final Map metadata,
      'chains': final List chain,
      'upload': final int sent,
      'download': final int received,
    })
      NetworkSession(
        pid: 0,
        localAddress: metadata['sourceIP'] as String? ?? '',
        localPort: int.tryParse('${metadata['sourcePort']}') ?? 0,
        remoteAddress:
            (metadata['destinationIP'] as String?)?.isNotEmpty == true
            ? metadata['destinationIP'] as String
            : metadata['host'] as String? ?? '',
        remotePort: int.tryParse('${metadata['destinationPort']}') ?? 0,
        processPath: (metadata['processPath'] as String?)?.isNotEmpty == true
            ? metadata['processPath'] as String
            : metadata['process'] as String? ?? '',
        protocol: metadata['network'] == 'udp'
            ? SessionProtocol.udp
            : SessionProtocol.tcp,
        observedRoute: chain.contains('Relink')
            ? SessionRoute.relink
            : chain.contains('DIRECT')
            ? SessionRoute.direct
            : SessionRoute.unknown,
        sent: sent,
        received: received,
      ),
];
