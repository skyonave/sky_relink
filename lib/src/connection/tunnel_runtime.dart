import '../profiles/profile.dart';
import '../sessions/session.dart';
import 'relink_log.dart';

typedef InstallProgress = void Function(String stage, double fraction);

enum EngineInstallState { missing, outdated, installed }

abstract interface class TunnelRuntime {
  Future<EngineInstallState> installState();
  Future<void> install({InstallProgress? onProgress});
  Future<void> connect(Profile profile);
  Future<void> cancelConnect();
  Future<void> disconnect();
  Future<TunnelTraffic> traffic();
  Future<int?> check(Profile profile, {required bool connected});
  Future<List<RelinkLog>> engineLogs();
}

abstract interface class RoutedSessionSource {
  Future<List<NetworkSession>> routedSessions();
}

abstract interface class TunnelAddressSource {
  String? get tunnelAddress;
}

final class TunnelTraffic {
  const TunnelTraffic(this.received, this.sent, {this.recovering = false});
  final int received;
  final int sent;
  final bool recovering;
}

final class TunnelError implements Exception {
  const TunnelError(this.message);
  final String message;
}
