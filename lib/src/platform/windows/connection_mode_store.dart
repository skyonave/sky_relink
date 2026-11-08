import 'dart:convert';
import 'dart:io';

import '../../connection/connection_mode.dart';

final class ConnectionModeStore {
  const ConnectionModeStore({this.file});
  final File? file;

  File get _file {
    if (file case final configured?) return configured;
    final directory = Platform.environment['LOCALAPPDATA'];
    if (directory == null)
      throw StateError('Local application data unavailable');
    return File('$directory\\SkyRelink\\connection-mode.json');
  }

  Future<ConnectionMode> load() async {
    final file = _file;
    if (!await file.exists()) return ConnectionMode.tunnel;
    if (await file.length() > 4096) {
      throw const FormatException('Connection mode file too large');
    }
    final data = jsonDecode(await file.readAsString());
    if (data case {'mode': final String mode}) {
      return ConnectionMode.values.byName(mode);
    }
    throw const FormatException('Invalid connection mode');
  }

  Future<void> save(ConnectionMode mode) async {
    final file = _file;
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({'mode': mode.name}),
        flush: true,
      );
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
