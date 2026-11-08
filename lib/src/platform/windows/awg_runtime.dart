import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../connection/tunnel_runtime.dart';
import '../../connection/relink_log.dart';
import '../../profiles/profile.dart';
import 'awg_configuration.dart';
import 'awg_log.dart';
import 'routing_runtime.dart';
import 'outbound_configuration.dart';

const _service = 'SkyRelinkTunnel';
const _runtimeFiles = ['relink_awg_worker.exe', 'tunnel.dll', 'wintun.dll'];
const _networkTimeout = Duration(seconds: 5);

TunnelRuntime? resolveTunnel(Profile profile, void Function(RelinkLog) log) {
  if (!Platform.isWindows) return null;
  if (profile.protocolId == 'amneziawg' && profile.configuration != null) {
    return WindowsAwgRuntime(log);
  }
  return supportsProxyProfile(profile)
      ? WindowsRoutingRuntime(log, profile: profile, useRoutingRules: false)
      : null;
}

final class WindowsAwgRuntime implements TunnelRuntime, TunnelAddressSource {
  WindowsAwgRuntime(this._log);

  final void Function(RelinkLog) _log;

  void _event(
    LogSource source,
    String message, [
    LogLevel level = LogLevel.info,
  ]) => _log(RelinkLog.now(source, level, message));

  static final _admin = DynamicLibrary.open('shell32.dll')
      .lookupFunction<Int32 Function(), int Function()>('IsUserAnAdmin');

  final _directory = Directory(
    '${Platform.environment['ProgramW6432'] ?? Platform.environment['ProgramFiles']}\\SkyRelinkTunnel',
  );
  final _system = '${Platform.environment['SystemRoot']}\\System32';
  File get _worker => File('${_directory.path}\\relink_awg_worker.exe');
  File get _config => File('${_directory.path}\\active.conf');
  File get _lease => File('${_directory.path}\\network.lease');
  File get _adapterMarker => File('${_directory.path}\\adapter.guid');
  File get _networkFailure =>
      File('${_directory.path}\\last-network-failure.json');
  File get _ready =>
      File('${_directory.path}\\installed-v3.1.20260814-x64-network10');
  String get _command => '"${_worker.path}" --service';
  InternetAddress? _tunnelAddress;

  @override
  String? get tunnelAddress => _tunnelAddress?.address;
  final _healthClock = Stopwatch();
  TunnelTraffic _lastTraffic = const TunnelTraffic(0, 0);
  Object? _firstHealthFailure;
  int? _lastDataRx;
  bool _connectionWanted = false;
  bool _cancelRequested = false;

  void _requireAdministrator() {
    if (_admin() == 0) {
      throw const TunnelError(
        'Закройте Relink через трей и запустите от имени администратора.',
      );
    }
  }

  @override
  Future<EngineInstallState> installState() async {
    _requireAdministrator();
    for (final name in _runtimeFiles) {
      if (!await File('${_directory.path}\\$name').exists()) {
        return EngineInstallState.missing;
      }
    }
    if (await _ready.exists()) return EngineInstallState.installed;
    return EngineInstallState.outdated;
  }

  @override
  Future<void> install({InstallProgress? onProgress}) async {
    _requireAdministrator();
    onProgress?.call('Проверка файлов', 0.15);
    final appDirectory = File(Platform.resolvedExecutable).parent.path;
    final bundle = Directory('$appDirectory\\engines\\amneziawg');
    final manifest = File('${bundle.path}\\manifest.json');
    if (!await manifest.exists()) {
      throw const TunnelError(
        'В этой сборке Relink нет пакета движка для Windows.',
      );
    }
    final hashes = jsonDecode(await manifest.readAsString()) as Map;
    final files = <String, List<int>>{};
    for (final name in _runtimeFiles) {
      final file = File('${bundle.path}\\$name');
      if (!await file.exists() || await file.length() > 32 * 1024 * 1024) {
        throw const TunnelError('Пакет движка неполный.');
      }
      final bytes = await file.readAsBytes();
      if (sha256.convert(bytes).toString() != hashes[name]) {
        throw const TunnelError('Контрольная сумма пакета движка не совпала.');
      }
      files[name] = bytes;
    }
    onProgress?.call('Копирование движка', 0.55);
    await _secureDirectory();
    await disconnect();
    if (await _ready.exists()) await _ready.delete();
    for (final name in _runtimeFiles) {
      final file = File('${_directory.path}\\$name');
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const TunnelError('Небезопасный путь к движку.');
      }
      await file.writeAsBytes(files[name]!, flush: true);
    }
    onProgress?.call('Проверка библиотек', 0.9);
    if ((await _run(_worker.path, ['--check'])).exitCode != 0) {
      await _worker.delete();
      throw const TunnelError('Windows не смогла загрузить библиотеку движка.');
    }
    await _ready.writeAsString('verified\n', flush: true);
    onProgress?.call('Движок установлен', 1);
  }

  Future<void> _secureDirectory() async {
    final type = await FileSystemEntity.type(
      _directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) await _directory.create();
    if (type != FileSystemEntityType.directory &&
        type != FileSystemEntityType.notFound) {
      throw const TunnelError('Небезопасный путь к движку.');
    }
    final result = await _run('$_system\\icacls.exe', [
      _directory.path,
      '/inheritance:r',
      '/grant:r',
      '*S-1-5-18:(OI)(CI)F',
      '*S-1-5-32-544:(OI)(CI)F',
    ]);
    if (result.exitCode != 0) {
      throw const TunnelError('Не удалось защитить папку движка.');
    }
  }

  @override
  Future<void> connect(Profile profile) async {
    _cancelRequested = false;
    _requireAdministrator();
    final configuration = fullTunnelConfiguration(profile.configuration!);
    final addresses = RegExp(
      r'^Address\s*=\s*(.+)$',
      multiLine: true,
    ).firstMatch(configuration)!.group(1)!.split(',');
    final address = addresses
        .map((value) => InternetAddress.tryParse(value.trim().split('/').first))
        .whereType<InternetAddress>()
        .where((value) => value.type == InternetAddressType.IPv4)
        .firstOrNull;
    if (address == null) {
      throw const TunnelError('Для этого туннеля нужен IPv4-адрес из профиля.');
    }
    if (await installState() != EngineInstallState.installed)
      throw const TunnelError('Движок нужно установить.');
    await _secureDirectory();
    await disconnect();
    var created = false;
    try {
      await _config.writeAsString(configuration, flush: true);
      final registered = await _sc([
        'create',
        _service,
        'binPath=',
        '$_command $pid',
        'start=',
        'demand',
        'depend=',
        'Nsi/TcpIp',
        'DisplayName=',
        'Sky Relink TUN',
      ]);
      _event(
        LogSource.windows,
        'Регистрация службы (exit ${registered.exitCode})',
      );
      if (registered.exitCode != 0) {
        throw const TunnelError('Не удалось зарегистрировать службу туннеля.');
      }
      created = true;
      if ((await _sc(['sidtype', _service, 'unrestricted'])).exitCode != 0) {
        throw const TunnelError('Не удалось настроить права службы туннеля.');
      }
      if (_cancelRequested) throw const TunnelError('Подключение отменено.');
      final startupTime = DateTime.now();
      final deadline = Stopwatch()..start();
      _connectionWanted = true;
      await _lease.writeAsString('pending');
      _requireConnectionWanted();
      final started = await _sc([
        'start',
        _service,
      ], timeout: _remaining(deadline));
      _event(LogSource.windows, 'Запуск службы (exit ${started.exitCode})');
      if (started.exitCode != 0) {
        await _checkStartupFailure(startupTime);
        throw const TunnelError('Не удалось запустить службу туннеля.');
      }
      while (deadline.elapsed < _networkTimeout) {
        _requireConnectionWanted();
        final stats = await _statistics(timeout: _remaining(deadline));
        if (stats['last_handshake_time_sec'] case final int time
            when time > 0) {
          _event(LogSource.amnezia, 'Рукопожатие подтверждено');
          await _deleteTemporaryConfig();
          await _verifyTraffic(address).timeout(
            _remaining(deadline),
            onTimeout: () => throw const TunnelError(
              'Подключение не подтвердилось за 5 секунд.',
            ),
          );
          _requireConnectionWanted();
          await _lease.writeAsString('connected', flush: true);
          _requireConnectionWanted();
          _tunnelAddress = address;
          _lastDataRx = stats['data_rx_bytes'];
          _healthClock
            ..reset()
            ..start();
          _event(
            LogSource.windows,
            'Доступ в интернет через туннель подтверждён',
          );
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await _revokeLease();
      await _checkStartupFailure(startupTime);
      throw const TunnelError('Подключение не подтвердилось за 5 секунд.');
    } catch (error) {
      if (created) {
        try {
          await disconnect();
        } on TunnelError catch (error) {
          _event(LogSource.windows, error.message, LogLevel.error);
          throw const TunnelError(
            'Сбой подключения. Не удалось завершить откат сети. Откройте «Логи».',
          );
        }
      }
      if (!_cancelRequested) await _rememberNetworkFailure('Запуск', error);
      rethrow;
    } finally {
      if (!created) {
        await _revokeLease();
        await _discardTemporaryConfig();
      }
    }
  }

  void _requireConnectionWanted() {
    if (!_connectionWanted || _cancelRequested) {
      throw const TunnelError('Подключение отменено.');
    }
  }

  Duration _remaining(
    Stopwatch clock, {
    String message = 'Подключение не подтвердилось за 5 секунд.',
  }) {
    final remaining = _networkTimeout - clock.elapsed;
    if (remaining <= Duration.zero) throw TunnelError(message);
    return remaining;
  }

  Future<void> _revokeLease() async {
    _connectionWanted = false;
    try {
      await _lease.delete();
    } on PathNotFoundException {
      // The lease was already revoked.
    } on FileSystemException catch (error) {
      _event(
        LogSource.windows,
        'Не удалось отозвать network.lease (Windows error ${error.osError?.errorCode ?? '—'})',
        LogLevel.error,
      );
      // The service must still be stopped through SCM.
    }
  }

  Future<void> _deleteTemporaryConfig() async {
    try {
      await _config.delete();
    } on PathNotFoundException {
      // The temporary configuration has already been removed.
    } on FileSystemException catch (error) {
      _event(
        LogSource.windows,
        'Не удалось удалить active.conf (Windows error ${error.osError?.errorCode ?? '—'})',
        LogLevel.error,
      );
      throw const TunnelError(
        'Windows удерживает временный файл конфигурации. Откройте «Логи».',
      );
    }
  }

  Future<void> _discardTemporaryConfig() async {
    try {
      await _deleteTemporaryConfig();
    } on TunnelError {
      // The failed operation is logged; it cannot prevent network cleanup.
    }
  }

  @override
  Future<void> cancelConnect() async {
    _cancelRequested = true;
    await _revokeLease();
  }

  Future<void> _checkStartupFailure(DateTime started) async {
    try {
      final logs = await engineLogs();
      if (logs.any(
        (entry) =>
            !entry.time.isBefore(started) &&
            entry.message.contains('Unable to create Wintun interface'),
      )) {
        throw const TunnelError(
          'Windows не смогла запустить адаптер Wintun. Подробности в «Логах».',
        );
      }
      if (logs.any(
        (entry) =>
            !entry.time.isBefore(started) &&
            (entry.message.contains('duplicate tunnel IPv4 address') ||
                entry.message.contains(
                  'tunnel IPv4 address did not become usable',
                )),
      )) {
        throw const TunnelError(
          'Windows не подготовила IPv4-адрес туннеля. Подробности в «Логах».',
        );
      }
    } on FileSystemException {
      // Fall back to the service status when the engine log is unavailable.
    }
  }

  @override
  Future<void> disconnect() async {
    _requireAdministrator();
    await _revokeLease();
    final deadline = Stopwatch()..start();
    const cleanupTimeout = 'Windows ещё завершает очистку туннеля.';
    Duration remaining() => _remaining(deadline, message: cleanupTimeout);
    final result = await _sc(['qc', _service], timeout: remaining());
    final serviceExists = result.exitCode != 1060;
    if (serviceExists &&
        (result.exitCode != 0 ||
            !result.stdout.toString().toLowerCase().contains(
              _command.toLowerCase(),
            ))) {
      throw const TunnelError(
        'Windows не подтвердила, что служба туннеля принадлежит Relink.',
      );
    }
    try {
      if (serviceExists) await _stopOwnedService(remaining);
    } finally {
      _tunnelAddress = null;
      _healthClock.stop();
      _firstHealthFailure = null;
      _lastDataRx = null;
      _lastTraffic = const TunnelTraffic(0, 0);
      try {
        if (await _adapterMarker.exists()) {
          final cleanup = await _run(_worker.path, [
            '--cleanup',
          ], timeout: remaining());
          if (cleanup.exitCode != 0) {
            throw const TunnelError(
              'Windows не подтвердила удаление адаптера Relink.',
            );
          }
          _event(LogSource.windows, 'Удаление адаптера Relink подтверждено');
        }
      } finally {
        await _discardTemporaryConfig();
      }
    }
  }

  Future<void> _stopOwnedService(Duration Function() remaining) async {
    var stopped = await _sc(['stop', _service], timeout: remaining());
    while (stopped.exitCode == 1061) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      stopped = await _sc(['stop', _service], timeout: remaining());
    }
    if (![0, 1060, 1062].contains(stopped.exitCode)) {
      throw const TunnelError('Не удалось остановить туннель.');
    }
    final deleted = await _sc(['delete', _service], timeout: remaining());
    if (![0, 1072, 1060].contains(deleted.exitCode)) {
      throw const TunnelError('Не удалось удалить службу туннеля.');
    }
    while ((await _sc(['query', _service], timeout: remaining())).exitCode !=
        1060) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  @override
  Future<TunnelTraffic> traffic() async {
    final Map<String, int> values;
    try {
      values = await _statistics(timeout: const Duration(seconds: 1));
    } catch (error) {
      if (!_connectionWanted) rethrow;
      return _markRecovering(error);
    }
    if (values['service_state'] case 0 || 1) {
      const error = TunnelError('Служба туннеля остановилась.');
      await _rememberNetworkFailure('Служба туннеля', error);
      throw error;
    }
    try {
      final dataRx = values['data_rx_bytes'];
      final previousRx = _lastDataRx;
      final receivedData =
          dataRx != null && previousRx != null && dataRx > previousRx;
      if (dataRx != null) _lastDataRx = dataRx;
      if (values['rx_bytes'] case final received?) {
        _lastTraffic = TunnelTraffic(received, values['tx_bytes'] ?? 0);
      }
      if (_tunnelAddress case final address?
          when receivedData ||
              _firstHealthFailure != null ||
              _healthClock.elapsed >= const Duration(seconds: 1)) {
        if (!receivedData) await _verifyTraffic(address);
        _requireConnectionWanted();
        _healthClock.reset();
        if (_firstHealthFailure != null) {
          _firstHealthFailure = null;
          _event(LogSource.windows, 'Связь через туннель подтверждена снова');
        }
      } else if (!receivedData && !values.containsKey('rx_bytes')) {
        throw TunnelError(
          'Контроллер туннеля не ответил (Windows error ${values['uapi_error'] ?? '—'}).',
        );
      }
      return _lastTraffic;
    } catch (error) {
      if (!_connectionWanted) rethrow;
      return _markRecovering(error);
    }
  }

  Future<TunnelTraffic> _markRecovering(Object error) async {
    if (_firstHealthFailure == null) {
      _firstHealthFailure = error;
      _event(
        LogSource.windows,
        'Связь не подтверждена. Туннель остаётся включённым.',
        LogLevel.warning,
      );
      await _rememberNetworkFailure('Рабочий туннель', error);
    }
    return TunnelTraffic(
      _lastTraffic.received,
      _lastTraffic.sent,
      recovering: true,
    );
  }

  Future<void> _verifyTraffic(InternetAddress source) async {
    final tcp =
        Future.wait([
          _tryTcp(source, '1.1.1.1'),
          _tryTcp(source, '9.9.9.9'),
        ]).then((results) {
          if (!results.contains(true)) {
            throw const TunnelError('Через туннель нет доступа в интернет.');
          }
        });
    await Future.wait([tcp, _verifyDns()], eagerError: true);
  }

  Future<bool> _tryTcp(InternetAddress source, String destination) async {
    try {
      final socket = await Socket.connect(
        InternetAddress(destination),
        443,
        sourceAddress: source,
        timeout: const Duration(milliseconds: 1200),
      );
      socket.destroy();
      return true;
    } on SocketException catch (error) {
      _event(
        LogSource.windows,
        'Проверка TCP через туннель ($destination:443), Windows error ${error.osError?.errorCode ?? '—'}',
        LogLevel.warning,
      );
    }
    return false;
  }

  Future<void> _verifyDns() async {
    try {
      final resolved = await InternetAddress.lookup(
        'example.com',
        type: InternetAddressType.IPv4,
      ).timeout(const Duration(milliseconds: 1500));
      if (resolved.isNotEmpty) return;
    } on SocketException {
      // A working TCP path alone does not confirm that Windows DNS works.
    } on TimeoutException {
      // A working TCP path alone does not confirm that Windows DNS works.
    }
    throw const TunnelError('DNS перестал отвечать после запуска туннеля.');
  }

  @override
  Future<int?> check(Profile profile, {required bool connected}) async {
    _requireAdministrator();
    if (connected) {
      final address = _tunnelAddress;
      if (address == null) throw const TunnelError('Туннель уже остановлен.');
      await _verifyTraffic(address);
      _event(
        LogSource.amnezia,
        'Активный туннель отвечает на запрос состояния',
      );
      return null;
    }
    final configuration = fullTunnelConfiguration(profile.configuration!);
    _event(LogSource.amnezia, 'Проверка UDP-рукопожатия без запуска TUN');
    final result = await _run(
      _worker.path,
      ['--probe'],
      input: configuration,
      timeout: _networkTimeout,
    );
    final code = int.tryParse(result.stdout.toString().trim());
    if (result.exitCode == 0 && code != null && code > 0) {
      _event(LogSource.amnezia, 'Рукопожатие подтверждено за $code ms');
      return code;
    }
    throw TunnelError(switch (code) {
      -1 => 'Движок отклонил конфигурацию профиля.',
      -2 => 'Не удалось разрешить адрес сервера.',
      -3 => 'Не удалось открыть UDP-сокет для проверки.',
      -4 => 'Сервер не подтвердил UDP-рукопожатие AmneziaWG.',
      _ => 'Не удалось запустить проверку движка (exit ${result.exitCode}).',
    });
  }

  @override
  Future<List<RelinkLog>> engineLogs() async {
    final logs = await readAwgLog(File('${_directory.path}\\log.bin'));
    try {
      if (await _networkFailure.length() > 4096) return logs;
      final failure = jsonDecode(await _networkFailure.readAsString());
      if (failure case {
        'time': final String time,
        'message': final String message,
      }) {
        if (DateTime.tryParse(time) case final date?) {
          return [
            ...logs,
            RelinkLog(date, LogSource.windows, LogLevel.error, message),
          ];
        }
      }
    } on FileSystemException {
      // Older versions do not record client failures.
    } on FormatException {
      // Ignore an interrupted write.
    }
    return logs;
  }

  Future<void> _rememberNetworkFailure(String stage, Object error) async {
    final reason = error is TunnelError
        ? error.message
        : error.runtimeType.toString();
    try {
      await _networkFailure.writeAsString(
        jsonEncode({
          'time': DateTime.now().toIso8601String(),
          'message': '$stage · $reason',
        }),
      );
    } on FileSystemException {
      // Diagnostic persistence is best effort.
    }
  }

  Future<Map<String, int>> _statistics({required Duration timeout}) async {
    final result = await _run(_worker.path, ['--stats'], timeout: timeout);
    return {
      for (final match in RegExp(
        r'^(rx_bytes|tx_bytes|last_handshake_time_sec|data_rx_bytes|uapi_error|service_state)=(\d+)\r?$',
        multiLine: true,
      ).allMatches(result.stdout.toString()))
        match.group(1)!: int.parse(match.group(2)!),
    };
  }

  Future<ProcessResult> _sc(
    List<String> arguments, {
    Duration timeout = _networkTimeout,
  }) => _run('$_system\\sc.exe', arguments, timeout: timeout);

  Future<ProcessResult> _run(
    String executable,
    List<String> arguments, {
    String? input,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      runInShell: false,
    );
    final output = process.stdout.transform(systemEncoding.decoder).join();
    final errors = process.stderr.drain<void>();
    try {
      if (input != null) process.stdin.add(utf8.encode(input));
      final code = await Future.wait([process.stdin.close(), process.exitCode])
          .timeout(timeout);
      await errors;
      return ProcessResult(process.pid, code[1] as int, await output, '');
    } on TimeoutException {
      process.kill();
      throw const TunnelError('Windows не ответила на запрос к движку.');
    }
  }
}
