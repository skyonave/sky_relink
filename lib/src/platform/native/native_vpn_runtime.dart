import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import '../../connection/relink_log.dart';
import '../../connection/tunnel_runtime.dart';
import '../../connection/proxy_outbound.dart';
import '../../connection/awg_configuration.dart';
import '../../localization/relink_strings.dart';
import '../../profiles/profile.dart';
import '../../sessions/session.dart';
import '../../routing/routing_rules.dart';
import '../windows/routing_rule_store.dart';

class NativeVpnRuntime implements TunnelRuntime {
  NativeVpnRuntime({this.rules});
  final RoutingRuleStore? rules;
  static bool get available =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
  static const _channel = MethodChannel('dev.skyonet.sky_relink/vpn');
  bool _cancelled = false;
  Map<Object?, Object?> latest = {};
  static String describeHealth(Object? code) => tr(switch (code) {
    'ok' => TextId.tunnelInternetConfirmed,
    'offline' => TextId.noPhysicalNetwork,
    'dns' => TextId.endpointDnsFailed,
    'refused' => TextId.checkRefused,
    'timeout' => TextId.checkTimedOut,
    'probeUnavailable' => TextId.profileCheckUnavailable,
    'unreachable' => TextId.noProbeResponse,
    _ => TextId.checking,
  });
  static Future<Map<Object?, Object?>> status() async =>
      await _channel.invokeMapMethod<Object?, Object?>('status') ?? {};
  static bool supports(Profile? profile) =>
      supportsProxyProfile(profile) ||
      (profile?.protocolId == 'amneziawg' && profile?.configuration != null);

  @override
  Future<void> connect(Profile profile) async {
    _cancelled = false;
    if (await _channel.invokeMethod<bool>('prepare') != true || _cancelled) {
      throw const TunnelError.cancelled();
    }
    final payload = await _payload(profile);
    if (_cancelled) throw const TunnelError.cancelled();
    try {
      await _channel.invokeMethod<void>('start', payload);
    } on PlatformException catch (error) {
      if (_cancelled) throw const TunnelError.cancelled();
      throw TunnelError(
        error.code == 'vpn_permission'
            ? tr(
                Platform.isMacOS
                    ? TextId.macAdminRequired
                    : TextId.vpnPermissionRequired,
              )
            : tr(TextId.androidVpnFailure, [error.code]),
      );
    }
    await _waitForStart(profile);
  }

  Future<Map<String, String>> _payload(Profile profile) async {
    final routing = await rules?.load();
    final endpoint = profileEndpoint(profile);
    late final List<InternetAddress> addresses;
    try {
      addresses = await InternetAddress.lookup(endpoint.host)
          .timeout(const Duration(seconds: 10));
    } on SocketException {
      throw TunnelError(tr(TextId.endpointDnsFailed));
    } on TimeoutException {
      throw TunnelError(tr(TextId.checkTimedOut));
    }
    final address =
        addresses
            .where((ip) => ip.type == InternetAddressType.IPv4)
            .firstOrNull ??
        addresses.first;
    int? port;
    String? password, naive;
    if (profile.protocolId == 'naive') {
      final reservation = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      port = reservation.port;
      await reservation.close();
      final random = Random.secure();
      password = base64Url.encode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      final transport = buildNaiveTransport(
        profile,
        address,
        socksPort: port,
        socksUsername: 'relink',
        socksPassword: password,
      );
      transport['log'] = {'level': 'info'};
      if (Platform.isMacOS) {
        transport['route'] = {
          ...transport['route'] as Map<String, Object?>,
          'auto_detect_interface': true,
        };
      }
      naive = jsonEncode(transport);
    }
    final awg = profile.protocolId == 'amneziawg'
        ? parseAwgConfiguration(profile.configuration!)
        : null;
    final dns = awg?['[Interface]']?['DNS']?.split(',').map((s) {
      final ip = InternetAddress(s.trim());
      return 'udp://${ip.type == InternetAddressType.IPv6 ? '[${ip.address}]' : ip.address}:53#Relink';
    }).toList();
    final outbound = awg != null
        ? _awgOutbound(awg, address, endpoint.port)
        : buildProxyOutbound(
            profile,
            serverAddress: address,
            naiveSocksPort: port,
            naiveSocksUsername: 'relink',
            naiveSocksPassword: password,
          );
    final config = {
      'mode': 'rule',
      if (Platform.isMacOS) 'find-process-mode': 'always',
      'log-level': 'info',
      'ipv6': false,
      'tun': {
        'enable': true,
        'stack': 'gvisor',
        'file-descriptor': 3,
        'auto-route': false,
        'auto-detect-interface': Platform.isMacOS,
        'mtu': 1400,
        if (Platform.isIOS || Platform.isMacOS)
          'inet6-address': ['fdfe:dcba:9876::1/126'],
        'inet4-address': ['198.18.0.1/30'],
        'dns-hijack': ['any:53'],
      },
      'dns': {
        'enable': true,
        'ipv6': false,
        'enhanced-mode': routing == null ? 'redir-host' : 'fake-ip',
        if (routing != null) 'fake-ip-range': '198.19.0.1/16',
        'nameserver': routing?.fallback == RoutingAction.direct
            ? [
                'https://1.1.1.1/dns-query#DIRECT',
                'https://8.8.8.8/dns-query#DIRECT',
              ]
            : dns ??
                  [
                    'https://1.1.1.1/dns-query#Relink',
                    'https://8.8.8.8/dns-query#Relink',
                  ],
      },
      'proxies': [outbound],
      'rules': routing == null
          ? ['MATCH,Relink']
          : buildRoutingRules(routing.rules, fallback: routing.fallback),
    };
    return {
      'id': profile.id,
      'config': jsonEncode(config),
      if (naive != null) 'naive': naive,
      'title': profile.name,
      'host': endpoint.host,
      'stop': tr(TextId.disconnect),
    };
  }

  Future<void> _waitForStart(Profile profile) async {
    try {
      for (var i = 0; i < 120; i++) {
        final state = await status();
        if (_cancelled) throw const TunnelError.cancelled();
        if (const {'connected', 'recovering'}.contains(state['phase']) &&
            state['id'] == profile.id)
          return;
        if (state['phase'] != 'starting')
          throw TunnelError(
            tr(TextId.androidVpnFailure, [state['error'] ?? 'service']),
          );
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      throw TunnelError(tr(TextId.androidVpnFailure, ['timeout']));
    } catch (_) {
      await disconnect();
      rethrow;
    }
  }

  @override
  Future<void> cancelConnect() async {
    _cancelled = true;
    await disconnect();
  }

  @override
  Future<void> disconnect() async {
    await _channel.invokeMethod<void>('stop');
    for (var i = 0; i < 80; i++) {
      if (const {'error', 'idle'}.contains((await status())['phase'])) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TunnelError(tr(TextId.androidVpnFailure, ['stop']));
  }

  @override
  Future<TunnelTraffic> traffic() async => readTraffic(await status());

  TunnelTraffic readTraffic(Map<Object?, Object?> snapshot) {
    latest = snapshot;
    final phase = latest['phase'];
    if (phase != 'connected' && phase != 'recovering')
      throw TunnelError(tr(TextId.tunnelLost));
    return TunnelTraffic(
      latest['rx'] as int? ?? 0,
      latest['tx'] as int? ?? 0,
      recovering: phase == 'recovering',
    );
  }

  @override
  Future<EngineInstallState> installState() async =>
      EngineInstallState.installed;
  @override
  Future<void> install({InstallProgress? onProgress}) async {}
  @override
  Future<int?> check(Profile profile, {required bool connected}) async {
    final before = await status();
    if (!connected ||
        before['phase'] != 'connected' ||
        before['id'] != profile.id) {
      throw TunnelError(tr(TextId.profileCheckUnavailable));
    }
    await _channel.invokeMethod<void>('probe', {'id': profile.id});
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsed < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final sample = await status();
      if (sample['id'] != profile.id || sample['phase'] != 'connected') {
        throw TunnelError(tr(TextId.tunnelLost));
      }
      if (sample['checkedAt'] != null &&
          sample['checkedAt'] != before['checkedAt']) {
        if (sample['health'] == 'ok') return sample['delay'] as int?;
        throw TunnelError(describeHealth(sample['health']));
      }
    }
    throw TunnelError(tr(TextId.checkTimedOut));
  }

  @override
  Future<List<RelinkLog>> engineLogs() async => const [];
}

final class MacVpnRuntime extends NativeVpnRuntime
    implements RoutedSessionSource {
  MacVpnRuntime({super.rules});

  @override
  Future<List<RelinkLog>> engineLogs() async {
    final rows = await NativeVpnRuntime._channel.invokeListMethod<Object?>(
      'logs',
    );
    return [
      for (final row in rows ?? const [])
        if (row case [final int time, final String code, final int delay])
          RelinkLog(
            DateTime.fromMillisecondsSinceEpoch(time),
            LogSource.mihomo,
            const {'connected', 'stopped', 'ok'}.contains(code)
                ? LogLevel.info
                : LogLevel.warning,
            switch (code) {
              'connected' => tr(TextId.tunnelConnected),
              'stopped' => tr(TextId.tunnelDisconnected),
              'ok' => tr(TextId.handshakeWithLatency, [delay]),
              'unreachable' => NativeVpnRuntime.describeHealth(code),
              'vpn_permission' => tr(TextId.macAdminRequired),
              _ => tr(TextId.androidVpnFailure, [code]),
            },
          ),
    ];
  }

  @override
  Future<List<NetworkSession>> routedSessions() async {
    final rows = await NativeVpnRuntime._channel.invokeListMethod<Object?>(
      'sessions',
    );
    return rows?.map(NetworkSession.fromMessage).nonNulls.toList() ?? [];
  }

  @override
  Future<int?> check(Profile profile, {required bool connected}) async {
    if (connected) return super.check(profile, connected: true);
    try {
      return await NativeVpnRuntime._channel.invokeMethod<int>(
        'check',
        await _payload(profile),
      );
    } on PlatformException catch (error) {
      throw TunnelError(
        error.code == 'unreachable'
            ? NativeVpnRuntime.describeHealth(error.code)
            : tr(TextId.androidVpnFailure, [error.code]),
      );
    }
  }
}

Map<String, Object?> _awgOutbound(
  Map<String, Map<String, String>> sections,
  InternetAddress endpoint,
  int port,
) {
  final local = sections['[Interface]']!, peer = sections['[Peer]']!;
  final addresses = local['Address']!
      .split(',')
      .map((a) => InternetAddress(a.trim().split('/').first))
      .toList();
  if (addresses.map((ip) => ip.type).toSet().length != addresses.length)
    throw const FormatException('Duplicate address family');
  final options = <String, Object?>{
    'version': 3,
    'header-protection-key': local['HeaderProtectionKey']!,
  };
  for (final entry in local.entries) {
    if (const {
      'PrivateKey',
      'Address',
      'DNS',
      'MTU',
      'HeaderProtectionKey',
    }.contains(entry.key))
      continue;
    final key = entry.key
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]}-${m[2]}')
        .toLowerCase();
    final value = entry.value;
    options[key] = switch (key) {
      'disable-cookies' || 'random-trailers' => switch (value.toLowerCase()) {
        'on' || 'true' || '1' => true,
        'off' || 'false' || '0' => false,
        _ => throw const FormatException('Invalid AWG option'),
      },
      'jc' ||
      'jmin' ||
      'jmax' ||
      's1' ||
      's2' ||
      's3' ||
      's4' => int.parse(value),
      _ => value,
    };
  }
  return {
    'name': 'Relink',
    'type': 'wireguard',
    'server': endpoint.address,
    'port': port,
    for (final ip in addresses)
      (ip.type == InternetAddressType.IPv4 ? 'ip' : 'ipv6'): ip.address,
    'private-key': local['PrivateKey'],
    'public-key': peer['PublicKey'],
    'udp': true,
    if (peer['PresharedKey'] != null) 'pre-shared-key': peer['PresharedKey'],
    if (peer['PersistentKeepalive'] != null)
      'persistent-keepalive': int.parse(peer['PersistentKeepalive']!),
    'mtu': int.parse(local['MTU'] ?? '1280'),
    'amnezia-wg-option': options,
  };
}
