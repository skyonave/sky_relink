import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/connection/tunnel_runtime.dart';
import 'package:sky_relink/src/platform/windows/awg_startup_probe.dart';

void main() {
  test('startup tolerates a transient DNS failure', () async {
    var attempts = 0;
    await confirmAwgStartup(
      probe: () async {
        if (++attempts == 1) throw const TunnelError('DNS unavailable');
      },
      remaining: () => const Duration(seconds: 1),
      requireActive: () {},
    );
    expect(attempts, 2);
  });

  test('startup preserves the final failure when its budget expires', () async {
    const failure = TunnelError('DNS unavailable');
    var budget = const Duration(seconds: 1);
    await expectLater(
      confirmAwgStartup(
        probe: () async {
          budget = Duration.zero;
          throw failure;
        },
        remaining: () => budget,
        requireActive: () {},
      ),
      throwsA(same(failure)),
    );
  });

  test('cancelling while a retry is pending stops confirmation', () async {
    var attempts = 0;
    var cancelled = false;
    final result = confirmAwgStartup(
      probe: () async {
        attempts++;
        throw const TunnelError('DNS unavailable');
      },
      remaining: () => const Duration(seconds: 1),
      requireActive: () {
        if (cancelled) throw const TunnelError.cancelled();
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    cancelled = true;
    await expectLater(
      result,
      throwsA(
        isA<TunnelError>().having(
          (error) => error.cancelled,
          'cancelled',
          true,
        ),
      ),
    );
    expect(attempts, 1);
  });
}
