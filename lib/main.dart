import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/app/relink_app.dart';
import 'src/advanced/advanced_app.dart';
import 'src/platform/windows/windows_profile_store.dart';
import 'src/platform/windows/connection_mode_store.dart';

void main(List<String> arguments) {
  if (arguments.contains('--advanced')) {
    runApp(const AdvancedApp());
    return;
  }

  final localAppData = Platform.environment['LOCALAPPDATA'];
  runApp(
    RelinkApp(
      connectOnStartup:
          Platform.isWindows &&
          arguments.contains('--startup') &&
          arguments.contains('--startup-connect'),
      modeStore: Platform.isWindows ? const ConnectionModeStore() : null,
      profileStore: Platform.isWindows && localAppData != null
          ? WindowsProfileStore(localAppData)
          : null,
    ),
  );
  if (Platform.isWindows) {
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
