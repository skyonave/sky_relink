import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'relink_strings.dart';

final class RelinkLocale extends ChangeNotifier {
  RelinkLocale({this.file});

  static const _window = MethodChannel('dev.skyonet.sky_relink/window');
  final File? file;
  RelinkLanguage _language = RelinkLanguage.russian;
  RelinkLanguage get language => _language;

  Future<void> load() async {
    final settings = file;
    if (settings == null) return;
    try {
      if (await settings.exists() && await settings.length() <= 16) {
        accept((await settings.readAsString()).trim());
      }
    } on FileSystemException {
      // The application can still start with its default language.
    } on FormatException {
      // Invalid settings are equivalent to an unset language.
    }
  }

  void accept(Object? code) {
    final next = RelinkLanguage.fromCode(code);
    if (next == null) return;
    activeLanguage = next;
    if (_language == next) return;
    _language = next;
    notifyListeners();
  }

  Future<void> select(RelinkLanguage next) async {
    if (next == _language) return;
    if (file case final settings?) {
      await settings.parent.create(recursive: true);
      final temporary = File('${settings.path}.tmp');
      try {
        await temporary.writeAsString('${next.code}\n', flush: true);
        await temporary.rename(settings.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    }
    accept(next.code);
    unawaited(syncWindow());
  }

  Future<void> syncWindow() async {
    try {
      await _window.invokeMethod<void>('setLanguage', language.code);
    } on MissingPluginException {
      // Tests and non-Windows runners do not have the native window bridge.
    } on PlatformException {
      // The selection remains saved if the other window is unavailable.
    }
  }
}
