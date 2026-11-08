import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/connection/logs_page.dart';
import 'package:sky_relink/src/connection/relink_log.dart';
import 'package:sky_relink/src/ui/relink_theme.dart';

void main() {
  testWidgets('Log checkboxes independently filter exact values', (
    tester,
  ) async {
    final now = DateTime(2026, 11, 5);
    await tester.pumpWidget(
      MaterialApp(
        theme: relinkTheme(),
        home: Scaffold(
          body: LogsPage(
            entries: [
              RelinkLog(now, LogSource.relink, LogLevel.info, 'Info row'),
              RelinkLog(now, LogSource.relink, LogLevel.warning, 'Warning row'),
              RelinkLog(now, LogSource.windows, LogLevel.error, 'Error row'),
            ],
            engineLogsUnreadable: false,
            onRefresh: () {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('INFO').first);
    await tester.pumpAndSettle();
    expect(find.text('Info row'), findsNothing);
    expect(find.text('Warning row'), findsOneWidget);
    expect(find.text('Error row'), findsOneWidget);

    await tester.tap(find.text('Windows').first);
    await tester.pumpAndSettle();
    expect(find.text('Error row'), findsNothing);
    expect(find.text('Warning row'), findsOneWidget);
  });
}
