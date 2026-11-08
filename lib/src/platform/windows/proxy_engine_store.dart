import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../connection/tunnel_runtime.dart';

const _mainFiles = ['mihomo.exe', 'relink_awg_worker.exe'];
const _naiveFiles = ['sing-box.exe', 'libcronet.dll'];

final class ProxyEngineStore {
  ProxyEngineStore({required this.naive});
  final bool naive;

  Directory get _bundle => Directory(
    '${File(Platform.resolvedExecutable).parent.path}\\engines\\proxy',
  );
  Directory get directory => Directory(
    '${Platform.environment['ProgramW6432'] ?? Platform.environment['ProgramFiles']}\\SkyRelinkEngines',
  );
  String get worker => '${directory.path}\\relink_awg_worker.exe';
  File get mihomo => File('${directory.path}\\mihomo.exe');
  File get singBox => File('${directory.path}\\sing-box.exe');
  List<String> get _required => [..._mainFiles, if (naive) ..._naiveFiles];

  Future<Map<String, String>> _manifest() async {
    final file = File('${_bundle.path}\\manifest.json');
    if (!await file.exists() || await file.length() > 8192) {
      throw const TunnelError(
        'В сборке отсутствует пакет компонентов подключения.',
      );
    }
    final source = jsonDecode(await file.readAsString()) as Map;
    final hashes = <String, String>{};
    for (final name in _required) {
      final digest = source[name];
      if (digest is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
        throw const TunnelError('Пакет компонентов подключения неполный.');
      }
      hashes[name] = digest;
    }
    return hashes;
  }

  Future<EngineInstallState> installState() async {
    final marker = File('${directory.path}\\installed.json');
    if (!await marker.exists()) return EngineInstallState.missing;
    final expected = await _manifest();
    if (await marker.length() > 8192) return EngineInstallState.outdated;
    final stored = jsonDecode(await marker.readAsString()) as Map;
    for (final entry in expected.entries) {
      if (stored[entry.key] != entry.value ||
          !await File('${directory.path}\\${entry.key}').exists()) {
        return EngineInstallState.outdated;
      }
    }
    return EngineInstallState.installed;
  }

  Future<void> verify() async {
    final expected = await _manifest();
    for (final entry in expected.entries) {
      final file = File('${directory.path}\\${entry.key}');
      if (!await file.exists() ||
          (await sha256.bind(file.openRead()).first).toString() !=
              entry.value) {
        throw const TunnelError(
          'Проверка компонентов подключения не прошла. Установите их заново.',
        );
      }
    }
  }

  Future<void> install({InstallProgress? onProgress}) async {
    final hashes = await _manifest();
    onProgress?.call('Проверка компонентов', 0.1);
    for (final entry in hashes.entries) {
      final file = File('${_bundle.path}\\${entry.key}');
      if (!await file.exists() ||
          await file.length() > 256 * 1024 * 1024 ||
          (await sha256.bind(file.openRead()).first).toString() !=
              entry.value) {
        throw const TunnelError(
          'Контрольная сумма компонента подключения не совпала.',
        );
      }
    }
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type != FileSystemEntityType.directory &&
        type != FileSystemEntityType.notFound) {
      throw const TunnelError('Небезопасный путь к компонентам подключения.');
    }
    await directory.create();
    final system = Platform.environment['SystemRoot'];
    final acl = await Process.run('$system\\System32\\icacls.exe', [
      directory.path,
      '/inheritance:r',
      '/grant:r',
      '*S-1-5-18:(OI)(CI)F',
      '*S-1-5-32-544:(OI)(CI)F',
    ]);
    if (acl.exitCode != 0)
      throw const TunnelError('Не удалось защитить папку компонентов Relink.');
    final marker = File('${directory.path}\\installed.json');
    if (await marker.exists()) await marker.delete();
    for (final (index, entry) in hashes.entries.indexed) {
      onProgress?.call(
        'Копирование компонентов',
        0.2 + 0.65 * index / hashes.length,
      );
      final path = '${directory.path}\\${entry.key}';
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const TunnelError('Небезопасный путь к файлу компонента.');
      }
      await File('${_bundle.path}\\${entry.key}').copy(path);
    }
    await verify();
    final checked = await Process.run(mihomo.path, ['-v']);
    if (checked.exitCode != 0)
      throw const TunnelError(
        'Windows не смогла запустить компонент подключения.',
      );
    if (naive && (await Process.run(singBox.path, ['version'])).exitCode != 0) {
      throw const TunnelError(
        'Windows не смогла запустить компонент NaiveProxy.',
      );
    }
    await marker.writeAsString(jsonEncode(hashes), flush: true);
    onProgress?.call('Компоненты установлены', 1);
  }
}
