import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../platform/windows/session_monitor.dart' show UdpMonitorPermission;
import '../ui/relink_theme.dart';
import 'session.dart';

class SessionsPage extends StatefulWidget {
  const SessionsPage({
    required this.read,
    this.watchUdp,
    this.routedSessions,
    this.tunnelAddress,
    super.key,
  });

  final Future<List<NetworkSession>> Function() read;
  final Stream<List<NetworkSession>> Function()? watchUdp;
  final String? tunnelAddress;
  final List<NetworkSession>? routedSessions;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  List<NetworkSession> _tcp = const [];
  final _udp = <String, ({NetworkSession session, DateTime seen})>{};
  String _query = '';
  String? _udpError;
  SessionProtocol? _protocol;
  SessionRoute? _route;
  bool _reading = false, _hasResult = false, _failed = false;
  StreamSubscription<List<NetworkSession>>? _udpSubscription;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
  }

  void _tick() {
    if (widget.routedSessions != null) return;
    if (!_reading) unawaited(_refreshTcp());
    if (_udpSubscription == null && _udpError == null) {
      _udpSubscription = widget.watchUdp?.call().listen(
        _receiveUdp,
        onError: (Object error) {
          if (!mounted) return;
          _udpSubscription = null;
          setState(() {
            _udpError = error is UdpMonitorPermission
                ? tr(TextId.udpAdministratorRequired)
                : tr(TextId.udpMonitorStartFailed);
          });
        },
        cancelOnError: true,
      );
    }
  }

  @override
  void didUpdateWidget(SessionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routedSessions == null && widget.routedSessions != null) {
      _stopUdp();
      _udp.clear();
    } else if (oldWidget.routedSessions != null &&
        widget.routedSessions == null) {
      _udpError = null;
      _tick();
    }
  }

  void _stopUdp() {
    unawaited(_udpSubscription?.cancel());
    _udpSubscription = null;
  }

  Future<void> _refreshTcp() async {
    _reading = true;
    try {
      final result = await widget.read();
      if (mounted)
        setState(() {
          _tcp = result;
          _hasResult = true;
          _failed = false;
        });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _reading = false;
    }
  }

  void _receiveUdp(List<NetworkSession> result) {
    final now = DateTime.now();
    setState(() {
      _udp.removeWhere(
        (_, value) => now.difference(value.seen) > const Duration(seconds: 20),
      );
      for (final row in result) {
        _udp.remove(row.key);
        _udp[row.key] = (session: row, seen: now);
        if (_udp.length > 2048) _udp.remove(_udp.keys.first);
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _stopUdp();
    super.dispose();
  }

  Widget _udpErrorRow(String error) => Row(
    children: [
      Expanded(
        child: Text(error, style: const TextStyle(color: accent)),
      ),
      TextButton(
        onPressed: () {
          setState(() => _udpError = null);
          _tick();
        },
        child: Text(tr(TextId.retry)),
      ),
    ],
  );

  String _routeLabel(SessionRoute route) => switch (route) {
    SessionRoute.relink => 'Relink',
    SessionRoute.direct => tr(TextId.directRoute),
    SessionRoute.local => tr(TextId.localRoute),
    SessionRoute.unknown => tr(TextId.unknownRoute),
  };

  @override
  Widget build(BuildContext context) {
    final tunnel = widget.tunnelAddress;
    final sessions =
        (widget.routedSessions ??
                [..._tcp, ..._udp.values.map((value) => value.session)])
            .where(
              (row) =>
                  (_protocol == null || _protocol == row.protocol) &&
                  (_route == null || _route == row.route(tunnel)) &&
                  row.matches(_query),
            )
            .toList()
          ..sort((a, b) {
            final byProcess = normalizeProcess(a.processName)
                .compareTo(normalizeProcess(b.processName));
            return byProcess == 0
                ? a.endpoint.compareTo(b.endpoint)
                : byProcess;
          });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(TextId.sessionCount, [sessions.length]),
          style: const TextStyle(fontSize: 24),
        ),
        const SizedBox(height: 12),
        TextField(
          onChanged: (value) => setState(() => _query = value),
          style: controlTextStyle,
          decoration: InputDecoration(hintText: tr(TextId.sessionSearch)),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final protocol in [null, ...SessionProtocol.values])
              ChoiceChip(
                label: Text(
                  protocol?.name.toUpperCase() ?? tr(TextId.allProtocols),
                ),
                selected: _protocol == protocol,
                onSelected: (_) => setState(() => _protocol = protocol),
              ),
            for (final route in [SessionRoute.relink, SessionRoute.direct])
              FilterChip(
                label: Text(_routeLabel(route)),
                selected: _route == route,
                onSelected: (value) =>
                    setState(() => _route = value ? route : null),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (widget.routedSessions == null && _udpError != null)
          _udpErrorRow(_udpError!),
        if (_failed && widget.routedSessions == null)
          Text(
            tr(TextId.tcpSessionsRefreshFailed),
            style: const TextStyle(color: accent),
          )
        else if (!_hasResult &&
            widget.routedSessions == null &&
            sessions.isEmpty)
          Text(tr(TextId.readingSessions), style: const TextStyle(color: muted))
        else if (sessions.isEmpty)
          Text(
            tr(TextId.noMatchingSessions),
            style: const TextStyle(color: muted),
          ),
        if (sessions.isNotEmpty)
          Panel(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                horizontalMargin: 12,
                columnSpacing: 20,
                columns: [
                  DataColumn(label: Text(tr(TextId.process))),
                  const DataColumn(label: const Text('PID'), numeric: true),
                  DataColumn(label: Text(tr(TextId.protocol))),
                  DataColumn(label: Text(tr(TextId.source))),
                  DataColumn(label: Text(tr(TextId.destination))),
                  DataColumn(label: Text(tr(TextId.route))),
                ],
                rows: [
                  for (final row in sessions.take(200))
                    DataRow(
                      cells: [
                        DataCell(
                          Tooltip(
                            message: row.processPath.isEmpty
                                ? tr(TextId.pathUnavailable)
                                : row.processPath,
                            child: Text(
                              row.processName.isEmpty ? '—' : row.processName,
                            ),
                          ),
                        ),
                        DataCell(Text(row.pid == 0 ? '—' : '${row.pid}')),
                        DataCell(Text(row.protocol.name.toUpperCase())),
                        DataCell(Text(row.localEndpoint)),
                        DataCell(Text(row.endpoint)),
                        DataCell(
                          Text(
                            _routeLabel(row.route(tunnel)),
                            style: TextStyle(
                              color: row.route(tunnel) == SessionRoute.relink
                                  ? accent
                                  : foreground,
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        if (sessions.length > 200)
          Text(
            tr(TextId.sessionLimit, [sessions.length]),
            style: const TextStyle(color: muted),
          ),
      ],
    );
  }
}
