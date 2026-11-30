import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/app/relink_app.dart';
import 'src/profiles/protected_profile_store.dart';
import 'src/advanced/advanced_app.dart';
import 'src/platform/windows/windows_profile_store.dart';
import 'src/platform/windows/connection_mode_store.dart';
import 'src/localization/relink_locale.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final localAppData = Platform.environment['LOCALAPPDATA'];
  final directory = (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)
      ? await const MethodChannel('dev.skyonet.sky_relink/profile_storage')
            .invokeMethod<String>('directory')
      : null;
  final locale = RelinkLocale(
    file: Platform.isWindows && localAppData != null
        ? File('$localAppData\\SkyRelink\\language')
        : directory == null
        ? null
        : File.fromUri(Directory(directory).uri.resolve('language')),
  );
  await locale.load();
  if (arguments.contains('--advanced')) {
    runApp(AdvancedApp(locale: locale));
    return;
  }

  runApp(
    RelinkApp(
      locale: locale,
      connectOnStartup:
          Platform.isWindows &&
          arguments.contains('--startup') &&
          arguments.contains('--startup-connect'),
      modeStore: Platform.isWindows ? const ConnectionModeStore() : null,
      profileStore: Platform.isWindows && localAppData != null
          ? WindowsProfileStore(localAppData)
          : directory == null
          ? null
          : ProtectedProfileStore(Directory(directory)),
    ),
  );
  if (Platform.isWindows) {
    unawaited(locale.syncWindow());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      try {
        await const MethodChannel('dev.skyonet.sky_relink/window')
            .invokeMethod<void>('prepareAdvanced');
      } on PlatformException {
        // The window can still be created when requested.
      } on MissingPluginException {
        // Native window management is available in the Windows runner.
      }
    });
  }
}
