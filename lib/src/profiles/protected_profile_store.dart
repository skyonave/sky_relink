import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';

import 'profile.dart';
import 'profile_store.dart';

class ProtectedProfileStore implements ProfileStore {
  ProtectedProfileStore(Directory directory)
    : _file = File.fromUri(directory.uri.resolve('profiles.bin'));
  static const _channel = MethodChannel(
    'dev.skyonet.sky_relink/profile_storage',
  );
  static const _maxSize = 16 * 1024 * 1024;
  final File _file;
  Future<String>? _installation;

  @override
  Future<String> installationId() => _installation ??= _loadInstallation();

  Future<String> _loadInstallation() async {
    try {
      final file = File.fromUri(_file.parent.uri.resolve('installation.bin'));
      if (await file.exists()) {
        if (await file.length() > 4096) {
          throw const FormatException('Invalid installation identity');
        }
        final bytes = await _transform('unprotect', await file.readAsBytes());
        final value = utf8.decode(bytes);
        if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value)) {
          throw const FormatException('Invalid installation identity');
        }
        return value;
      }
      final random = Random.secure();
      final value = base64Url
          .encode(List<int>.generate(32, (_) => random.nextInt(256)))
          .replaceAll('=', '');
      final encrypted = await _transform(
        'protect',
        Uint8List.fromList(utf8.encode(value)),
      );
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      try {
        await temporary.writeAsBytes(encrypted, flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
      return value;
    } catch (_) {
      _installation = null;
      rethrow;
    }
  }

  @override
  Future<StoredProfiles?> load() async {
    if (!await _file.exists()) return null;
    if (await _file.length() > _maxSize)
      throw const FormatException('Profile store is too large');
    final bytes = await _transform('unprotect', await _file.readAsBytes());
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (data['version'] != 1)
      throw const FormatException('Unsupported profile store');
    final profiles = <Profile>[
      for (final value in data['profiles'] as List)
        Profile(
          value['id'] as String,
          value['name'] as String,
          value['protocol'] as String,
          value['endpoint'] as String,
          protocolId: value['protocolId'] as String?,
          configuration: value['configuration'] as String?,
          subscriptionUrl: value['subscriptionUrl'] as String?,
          subscription: switch (value['subscription']) {
            {'id': final String id, 'host': final String host} => (
              id: id,
              host: host,
            ),
            _ => null,
          },
          settings: Map<String, String>.from(value['settings'] as Map),
          credentials: Map<String, String>.from(value['credentials'] as Map),
        ),
    ];
    return (profiles: profiles, selectedId: data['selectedId'] as String?);
  }

  @override
  Future<void> save(StoredProfiles snapshot) async {
    final bytes = utf8.encode(
      jsonEncode({
        'version': 1,
        'selectedId': snapshot.selectedId,
        'profiles': [
          for (final p in snapshot.profiles)
            {
              'id': p.id,
              'name': p.name,
              'protocol': p.protocol,
              'endpoint': p.endpoint,
              'protocolId': p.protocolId,
              'configuration': p.configuration,
              if (p.subscriptionUrl != null)
                'subscriptionUrl': p.subscriptionUrl,
              if (p.subscription case final source?)
                'subscription': {'id': source.id, 'host': source.host},
              'settings': p.settings,
              'credentials': p.credentials,
            },
        ],
      }),
    );
    if (bytes.length > _maxSize - 4096)
      throw const FormatException('Profile store is too large');
    final encrypted = await _transform('protect', bytes);
    await _file.parent.create(recursive: true);
    final temporary = File('${_file.path}.tmp');
    try {
      await temporary.writeAsBytes(encrypted, flush: true);
      if (Platform.isIOS || Platform.isAndroid) {
        final previous = await load();
        if (previous != null) {
          final next = {for (final p in snapshot.profiles) p.id: p};
          final invalid = previous.profiles
              .where((old) {
                final p = next[old.id];
                return p == null ||
                    p.endpoint != old.endpoint ||
                    p.protocolId != old.protocolId ||
                    p.configuration != old.configuration ||
                    !mapEquals(p.settings, old.settings) ||
                    !mapEquals(p.credentials, old.credentials);
              })
              .map((p) => p.id)
              .toList();
          if (invalid.isNotEmpty) {
            const vpn = MethodChannel('dev.skyonet.sky_relink/vpn');
            await vpn.invokeMethod<void>('forget', {'ids': invalid});
          }
        }
      }
      await temporary.rename(_file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<Uint8List> _transform(String method, Uint8List data) async =>
      (await _channel.invokeMethod<Uint8List>(method, data)) ??
      (throw const FormatException('Empty storage response'));
}
