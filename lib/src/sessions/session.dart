String normalizeProcess(String value) =>
    value.trim().replaceAll('/', '\\').toLowerCase();

enum SessionProtocol { tcp, udp }

enum SessionRoute { relink, direct, local, unknown }

final class NetworkSession {
  const NetworkSession({
    required this.pid,
    required this.localAddress,
    required this.localPort,
    required this.remoteAddress,
    required this.remotePort,
    required this.processPath,
    this.protocol = SessionProtocol.tcp,
    this.observedRoute = SessionRoute.unknown,
    this.sent,
    this.received,
  });

  final int pid, localPort, remotePort;
  final String localAddress, remoteAddress, processPath;
  final SessionProtocol protocol;
  final SessionRoute observedRoute;
  final int? sent, received;

  String get localEndpoint => localAddress.contains(':')
      ? '[$localAddress]:$localPort'
      : '$localAddress:$localPort';

  SessionRoute route(String? tunnelAddress) =>
      localAddress == tunnelAddress ? SessionRoute.relink : observedRoute;

  String get key => '${protocol.name}|$pid|$localEndpoint|$endpoint';

  String get processName => processPath.split(RegExp(r'[\\/]')).last;
  String get endpoint => remoteAddress.contains(':')
      ? '[$remoteAddress]:$remotePort'
      : '$remoteAddress:$remotePort';

  List<Object?> toMessage() => [
    pid,
    localAddress,
    localPort,
    remoteAddress,
    remotePort,
    processPath,
    protocol.index,
    observedRoute.index,
    sent,
    received,
  ];

  static NetworkSession? fromMessage(Object? value) {
    if (value
        case [
          final int pid,
          final String local,
          final int localPort,
          final String remote,
          final int remotePort,
          final String path,
          final int protocol,
          final int route,
          final int? sent,
          final int? received,
        ]
        when protocol >= 0 &&
            protocol < SessionProtocol.values.length &&
            route >= 0 &&
            route < SessionRoute.values.length) {
      return NetworkSession(
        pid: pid,
        localAddress: local,
        localPort: localPort,
        remoteAddress: remote,
        remotePort: remotePort,
        processPath: path,
        protocol: SessionProtocol.values[protocol],
        observedRoute: SessionRoute.values[route],
        sent: sent,
        received: received,
      );
    }
    return null;
  }

  bool matches(String query) {
    final value = normalizeProcess(query);
    return normalizeProcess(processPath).contains(value) ||
        '$pid'.contains(value) ||
        endpoint.toLowerCase().contains(value);
  }
}
