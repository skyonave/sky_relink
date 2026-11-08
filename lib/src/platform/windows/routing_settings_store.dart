import 'dart:convert';
import 'dart:io';

final class RoutingSettingsStore {
  const RoutingSettingsStore({this.file});

  final File? file;

  File get _file {
    if (file case final configured?) return configured;
    final directory = Platform.environment['LOCALAPPDATA'];
    if (directory == null) {
      throw StateError('Local application data unavailable');
    }
    return File('$directory\\SkyRelink\\routing-settings.json');
  }

  Future<bool> loadStrictRoute() async {
    final file = _file;
    if (!await file.exists()) return true;
    if (await file.length() > 4096) {
      throw const FormatException('Routing settings file too large');
    }
    final data = jsonDecode(await file.readAsString());
    if (data case {'strictRoute': final bool value}) return value;
    throw const FormatException('Invalid strict routing setting');
  }

  Future<void> saveStrictRoute(bool value) async {
    final file = _file;
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({'strictRoute': value}),
        flush: true,
      );
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
