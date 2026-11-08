import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/platform/windows/session_monitor.dart';

void main() {
  test(
    'Windows TCP rows preserve process names and compare paths without case',
    () {
      final rows = parseWindowsSessions(
        '42\t10.66.0.2\t49250\t203.0.113.8\t443\tC:\\Apps\\FiReFoX.EXE\r\n'
        '43\t::1\t52301\t2001:db8::1\t443\t\r\n'
        'invalid\r\n',
      );
      expect(rows, hasLength(2));
      expect(rows.first.processName, 'FiReFoX.EXE');
      expect(rows.first.matches('c:/APPS/firefox.exe'), isTrue);
      expect(rows.first.matches('Firefox.EXE'), isTrue);
      expect(rows.first.endpoint, '203.0.113.8:443');
      expect(rows.last.endpoint, '[2001:db8::1]:443');
    },
  );
}
