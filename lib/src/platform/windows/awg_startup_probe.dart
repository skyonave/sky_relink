import 'dart:async';

import '../../connection/tunnel_runtime.dart';

/// Windows may publish the adapter before DNS can use the new routes.
Future<void> confirmAwgStartup({
  required Future<void> Function() probe,
  required Duration Function() remaining,
  required void Function() requireActive,
}) async {
  const retryInterval = Duration(milliseconds: 100);
  TunnelError? lastFailure;
  while (true) {
    requireActive();
    final budget = remaining();
    if (budget <= Duration.zero) {
      if (lastFailure != null) throw lastFailure;
      throw TimeoutException('AmneziaWG startup confirmation timed out');
    }
    try {
      await probe().timeout(budget);
      requireActive();
      return;
    } on TunnelError catch (error) {
      if (error.cancelled) rethrow;
      lastFailure = error;
    } on TimeoutException {
      requireActive();
      if (lastFailure != null) throw lastFailure;
      rethrow;
    }
    requireActive();
    final left = remaining();
    if (left <= Duration.zero) throw lastFailure;
    await Future<void>.delayed(left < retryInterval ? left : retryInterval);
  }
}
