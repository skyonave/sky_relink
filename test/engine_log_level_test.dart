import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/connection/relink_log.dart';

void main() {
  test('mihomo warning keeps its severity when the message contains error', () {
    expect(
      engineLogLevel(
        'time="15:48" level=warning msg="dial DIRECT error: connectex"',
      ),
      LogLevel.warning,
    );
    expect(engineLogLevel('level=error msg="dial failed"'), LogLevel.error);
  });
}
