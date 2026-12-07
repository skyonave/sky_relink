import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../profiles/profile.dart';

import '../ui/desktop_select.dart';
import '../ui/relink_theme.dart';
import 'tunnel_runtime.dart';
import 'connection_mode.dart';

export 'connection_mode.dart';

enum ConnectionCheck { idle, running, passed }

class ConnectionPage extends StatelessWidget {
  const ConnectionPage({
    required this.profile,
    required this.connected,
    required this.check,
    required this.onCheck,
    required this.onToggleConnection,
    required this.onChooseProfile,
    required this.busy,
    required this.mode,
    required this.onMode,
    this.rulesAvailable = false,
    this.modeLoading = false,
    this.connecting = false,
    this.onCancelConnection,
    this.error,
    this.traffic,
    this.handshakeMs,
    this.pingMs,
    this.connectionNote,
    this.installStage,
    this.installProgress,
    this.profiles = const [],
    this.onSelected,
    super.key,
  });

  final Profile? profile;
  final List<Profile> profiles;
  final ValueChanged<Profile>? onSelected;
  final bool connected;
  final ConnectionCheck check;
  final VoidCallback onCheck;
  final VoidCallback onToggleConnection;
  final VoidCallback onChooseProfile;
  final bool busy;
  final ConnectionMode mode;
  final ValueChanged<ConnectionMode> onMode;
  final bool rulesAvailable;
  final bool modeLoading;
  final bool connecting;
  final VoidCallback? onCancelConnection;
  final String? error;
  final TunnelTraffic? traffic;
  final int? handshakeMs, pingMs;
  final String? connectionNote;
  final String? installStage;
  final double? installProgress;

  @override
  Widget build(BuildContext context) {
    final profile = this.profile;
    final demo = profile != null && profile.protocolId == null;
    final direct = mode == ConnectionMode.direct;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    connected
                        ? Icons.check_circle_outline
                        : Icons.power_settings_new,
                    size: 21,
                    color: connected
                        ? (connectionNote == null ? success : accent)
                        : muted,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      installStage ??
                          (busy
                              ? tr(TextId.pleaseWait)
                              : connected
                              ? tr(
                                  connectionNote == null
                                      ? TextId.connected
                                      : TextId.tunnelEnabled,
                                )
                              : direct
                              ? tr(TextId.withoutVpn)
                              : tr(TextId.disconnected)),
                      style: const TextStyle(fontSize: 24),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child:
                        profiles.length > 1 &&
                            profile != null &&
                            onSelected != null
                        ? DesktopSelect<String>(
                            label: tr(TextId.chooseProfile),
                            value: profile.id,
                            options: {
                              for (final item in profiles) item.id: item.name,
                            },
                            onChanged: busy
                                ? null
                                : (id) => onSelected!(
                                    profiles.firstWhere((p) => p.id == id),
                                  ),
                          )
                        : Tooltip(
                            message:
                                profile?.endpoint ?? tr(TextId.chooseProfile),
                            child: TextButton(
                              onPressed: busy ? null : onChooseProfile,
                              style: TextButton.styleFrom(
                                alignment: Alignment.centerLeft,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                foregroundColor: foreground,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.dns_outlined,
                                    size: 16,
                                    color: muted,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      profile?.name ?? tr(TextId.chooseProfile),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const Icon(
                                    Icons.chevron_right,
                                    size: 15,
                                    color: muted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 8),
                  Visibility(
                    visible: !modeLoading,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: DesktopSelect<ConnectionMode>(
                      label: tr(TextId.connectionMode),
                      value: mode,
                      width: 120,
                      options: {
                        for (final option in ConnectionMode.values)
                          option: option.label,
                      },
                      disabled: {if (!rulesAvailable) ConnectionMode.rules},
                      onChanged: busy ? null : onMode,
                    ),
                  ),
                ],
              ),
              if (installProgress case final progress?) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: progress),
              ],
              if (connected) ...[
                if (connectionNote case final note?)
                  Text(note, style: const TextStyle(color: muted)),
                if (traffic?.recovering == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      tr(TextId.recoveringConnection),
                      style: const TextStyle(fontSize: 14, color: accent),
                    ),
                  ),
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 11),
                Row(
                  children: [
                    _Metric(
                      label: tr(TextId.ping),
                      value: demo
                          ? '42 ms'
                          : pingMs == null
                          ? '—'
                          : '$pingMs ms',
                    ),
                    _Metric(
                      label: tr(TextId.received),
                      value: demo ? '12.4 MB' : _bytes(traffic?.received),
                    ),
                    _Metric(
                      label: tr(TextId.sent),
                      value: demo ? '1.8 MB' : _bytes(traffic?.sent),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                height: 38,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: connecting
                          ? OutlinedButton(
                              onPressed: onCancelConnection,
                              child: Text(tr(TextId.cancel)),
                            )
                          : connected
                          ? OutlinedButton(
                              onPressed: busy || direct || profile == null
                                  ? null
                                  : onToggleConnection,
                              child: Text(tr(TextId.disconnect)),
                            )
                          : FilledButton(
                              onPressed: busy || direct || profile == null
                                  ? null
                                  : onToggleConnection,
                              child: Text(tr(TextId.connect)),
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            profile != null &&
                                !direct &&
                                !busy &&
                                check != ConnectionCheck.running
                            ? onCheck
                            : null,
                        child: Text(
                          check == ConnectionCheck.running
                              ? tr(TextId.checking)
                              : tr(TextId.check),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 12),
          Panel(
            padding: const EdgeInsets.all(12),
            child: Text(
              error!,
              style: const TextStyle(fontSize: 16, color: accent),
            ),
          ),
        ],
        if (check == ConnectionCheck.passed) ...[
          const SizedBox(height: 16),
          if (demo)
            Panel(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(TextId.profileCheck),
                          style: const TextStyle(fontSize: 17),
                        ),
                      ),
                      Text(
                        tr(TextId.serverReachable),
                        style: const TextStyle(fontSize: 14, color: success),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  const Divider(),
                  const SizedBox(height: 11),
                  Row(
                    children: [
                      _Metric(label: tr(TextId.latency), value: '37 ms'),
                      _Metric(label: tr(TextId.download), value: '124 Mbps'),
                      _Metric(label: tr(TextId.upload), value: '38 Mbps'),
                    ],
                  ),
                ],
              ),
            )
          else
            Panel(
              padding: const EdgeInsets.all(14),
              child: Text(
                handshakeMs != null
                    ? tr(TextId.handshakeWithLatency, [handshakeMs])
                    : tr(TextId.tunnelResponding),
                style: const TextStyle(color: success),
              ),
            ),
        ],
      ],
    );
  }
}

String _bytes(int? value) {
  if (value == null) return '—';
  if (value < 1000) return '$value B';
  if (value < 1000000) return '${(value / 1000).toStringAsFixed(1)} KB';
  return '${(value / 1000000).toStringAsFixed(1)} MB';
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 14, color: muted)),
        const SizedBox(height: 3),
        Text(value, style: const TextStyle(fontSize: 18)),
      ],
    ),
  );
}
