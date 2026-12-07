import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef StartupOptions = ({bool enabled, bool tray, bool connect});
typedef StartupRegistration = ({StartupOptions options, bool currentBuild});

abstract interface class StartupStore {
  Future<StartupRegistration> load();
  Future<void> save(StartupOptions options);
}

final class WindowsStartup implements StartupStore {
  const WindowsStartup({this.directory, this.executable});

  final Directory? directory;
  final File? executable;
  static const _description = 'Sky Relink startup v1 ';
  static Future<void> _pendingWrite = Future.value();

  String get _powerShell =>
      '${Platform.environment['SystemRoot']}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';

  Future<StartupRegistration> load() async {
    await _pendingWrite;
    final result = await _manage('read');
    final shortcut = jsonDecode(result);
    if (shortcut == null) {
      return (
        options: (enabled: false, tray: false, connect: false),
        currentBuild: true,
      );
    }
    final description = shortcut['description'] as String;
    final flags = RegExp(r'^Sky Relink startup v1 ([01])([01])$')
        .firstMatch(description);
    if (flags == null) throw const FormatException('Unknown startup shortcut');
    final options = (
      enabled: true,
      tray: flags[1] == '1',
      connect: flags[2] == '1',
    );
    return (
      options: options,
      currentBuild:
          (shortcut['target'] as String).toLowerCase() ==
              _powerShell.toLowerCase() &&
          shortcut['arguments'] == _arguments(options),
    );
  }

  Future<void> save(StartupOptions options) {
    final write = _pendingWrite.then((_) async {
      await _manage(
        options.enabled ? 'write' : 'remove',
        arguments: options.enabled ? _arguments(options) : '',
        description:
            '$_description${options.tray ? 1 : 0}${options.connect ? 1 : 0}',
      );
    });
    _pendingWrite = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  String _arguments(StartupOptions options) {
    final app = executable ?? File(Platform.resolvedExecutable);
    final flags = [
      '--startup',
      if (options.tray) '--startup-tray',
      if (options.connect) '--startup-connect',
    ].join(' ');
    String quote(String value) => "'${value.replaceAll("'", "''")}'";
    final script =
        'Start-Process -FilePath ${quote(app.path)} '
        '-WorkingDirectory ${quote(app.parent.path)} -Verb RunAs '
        '-ArgumentList ${quote(flags)}';
    return '-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand '
        '${_encode(script)}';
  }

  Future<String> _manage(
    String operation, {
    String arguments = '',
    String description = '',
  }) async {
    final result = await Process.run(
      _powerShell,
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-EncodedCommand',
        _encode(_shortcutScript),
      ],
      environment: {
        'SKY_RELINK_STARTUP_FOLDER': directory?.path ?? '',
        'SKY_RELINK_STARTUP_OPERATION': operation,
        'SKY_RELINK_STARTUP_TARGET': _powerShell,
        'SKY_RELINK_STARTUP_ARGS': arguments,
        'SKY_RELINK_STARTUP_DESCRIPTION': description,
      },
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError('Windows startup shortcut operation failed');
    }
    return result.stdout as String;
  }
}

String _encode(String script) {
  final bytes = ByteData(script.length * 2);
  for (var i = 0; i < script.length; i++) {
    bytes.setUint16(i * 2, script.codeUnitAt(i), Endian.little);
  }
  return base64.encode(bytes.buffer.asUint8List());
}

const _shortcutScript = r'''
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$folder = $env:SKY_RELINK_STARTUP_FOLDER
if (!$folder) { $folder = [Environment]::GetFolderPath('Startup') }
if (!$folder) { throw 'Startup folder unavailable' }
$link = Join-Path $folder 'Sky Relink.lnk'
$operation = $env:SKY_RELINK_STARTUP_OPERATION
$shell = New-Object -ComObject WScript.Shell
if (Test-Path -LiteralPath $link) {
  $previous = $shell.CreateShortcut($link)
  if ($operation -eq 'read') {
    @{description=$previous.Description; target=$previous.TargetPath;
      arguments=$previous.Arguments} | ConvertTo-Json -Compress
    return
  }
  if ($previous.Description -cnotmatch '^Sky Relink startup v1 [01][01]$') {
    throw 'Unexpected shortcut'
  }
  if ($operation -eq 'remove') {
    Remove-Item -LiteralPath $link
    return
  }
} elseif ($operation -eq 'read') {
  'null'
  return
}
if ($operation -ne 'write') { return }
[void][IO.Directory]::CreateDirectory($folder)
$parent = Split-Path -Parent $folder
$temp = Join-Path $parent ('SkyRelink-' + [Guid]::NewGuid() + '.lnk')
try {
  $shortcut = $shell.CreateShortcut($temp)
  $shortcut.TargetPath = $env:SKY_RELINK_STARTUP_TARGET
  $shortcut.WorkingDirectory = Split-Path -Parent $shortcut.TargetPath
  $shortcut.Arguments = $env:SKY_RELINK_STARTUP_ARGS
  $shortcut.Description = $env:SKY_RELINK_STARTUP_DESCRIPTION
  $shortcut.WindowStyle = 7
  $shortcut.Save()
  if ([IO.File]::Exists($link)) {
    [IO.File]::Replace($temp, $link, [NullString]::Value)
  } else {
    [IO.File]::Move($temp, $link)
  }
} finally {
  if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
}
''';
