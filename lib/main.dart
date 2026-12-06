import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/app/relink_app.dart';
import 'src/platform/native/native_vpn_runtime.dart';
import 'src/platform/windows/routing_rule_store.dart';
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
  final macDirectory = Platform.isMacOS && directory != null
      ? Directory(directory).uri
      : null;
  final rules = macDirectory == null
      ? const RoutingRuleStore()
      : RoutingRuleStore(
          file: File.fromUri(macDirectory.resolve('process-rules.json')),
          mac: true,
        );
  if (macDirectory != null) {
    unawaited(locale.syncWindow());
  }
  if (arguments.contains('--advanced')) {
    runApp(AdvancedApp(locale: locale, rules: rules));
    return;
  }

  runApp(
    RelinkApp(
      locale: locale,
      connectOnStartup:
          (Platform.isWindows || Platform.isMacOS) &&
          arguments.contains('--startup') &&
          arguments.contains('--startup-connect'),
      modeStore: Platform.isWindows
          ? const ConnectionModeStore()
          : macDirectory == null
          ? null
          : ConnectionModeStore(
              file: File.fromUri(macDirectory.resolve('connection-mode.json')),
            ),
      routingResolver: Platform.isMacOS
          ? (profile, _) => NativeVpnRuntime.supports(profile)
                ? MacVpnRuntime(rules: rules)
                : null
          : null,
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
