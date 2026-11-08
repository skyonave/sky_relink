import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/advanced/advanced_state.dart';
import 'package:sky_relink/src/platform/windows/routing_rule_store.dart';
import 'package:sky_relink/src/platform/windows/routing_runtime.dart';
import 'package:sky_relink/src/platform/windows/session_monitor.dart';
import 'package:sky_relink/src/routing/routing_rules.dart';
import 'package:sky_relink/src/sessions/session.dart';

void main() {
  test('Executable paths are normalized and override a basename rule', () {
    final rules = buildRoutingRules([
      RoutingRule(' FireFox.EXE '),
      RoutingRule('C:/Apps/FIREFOX.exe'),
    ]);
    expect(rules, [
      r'PROCESS-PATH,c:\apps\firefox.exe,DIRECT',
      'PROCESS-NAME,firefox.exe,DIRECT',
      'MATCH,Relink',
    ]);
    expect(() => RoutingRule('example.txt'), throwsFormatException);
    expect(() => RoutingRule('bad,rule.exe'), throwsFormatException);
  });

  test('Mixed exceptions use the opposite route and canonical targets', () {
    final exceptions = [
      RoutingRule('192.168.1.29/24', type: RoutingRuleType.subnet),
      RoutingRule(' Example.COM. ', type: RoutingRuleType.domain),
      RoutingRule('2001:0db8:1234::25/32', type: RoutingRuleType.subnet),
      RoutingRule('192.0.2.10', type: RoutingRuleType.subnet),
      RoutingRule('2001:db8::9', type: RoutingRuleType.subnet),
      RoutingRule('browser.exe'),
    ];
    expect(buildRoutingRules(exceptions, fallback: RoutingAction.direct), [
      'PROCESS-NAME,browser.exe,Relink',
      'DOMAIN-SUFFIX,example.com,Relink',
      'IP-CIDR,192.168.1.0/24,Relink',
      'IP-CIDR6,2001:db8::/32,Relink',
      'IP-CIDR,192.0.2.10/32,Relink',
      'IP-CIDR6,2001:db8::9/128,Relink',
      'MATCH,DIRECT',
    ]);
  });

  test('Domain and subnet input rejects syntax that would change the rule', () {
    for (final input in [
      'https://example.com',
      '*.example.com',
      'example.com,DIRECT',
      '127.0.0.1',
    ]) {
      expect(
        () => RoutingRule(input, type: RoutingRuleType.domain),
        throwsFormatException,
      );
    }
    for (final input in [
      '127.0.0.1/33',
      '2001:db8::/129',
      '127.0.0.1/-1',
      'fe80::1%3',
      '192.0.2.0/24,DIRECT',
    ]) {
      expect(
        () => RoutingRule(input, type: RoutingRuleType.subnet),
        throwsFormatException,
      );
    }
  });

  test('Saved process rules survive adding destination exceptions', () async {
    final dir = await Directory.systemTemp.createTemp('relink-rules-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/process-rules.json');
    final store = RoutingRuleStore(file: file);
    await file.writeAsString('["Old.EXE"]');
    expect((await store.load()).rules.single.displayTarget, 'Old.EXE');
    await file.writeAsString(
      '{"fallback":"direct","rules":['
      '{"target":"Browser.EXE","action":"tunnel"},'
      '{"target":"Ignored.exe","action":"direct"}]}',
    );
    final old = await store.load();
    expect(old.fallback, RoutingAction.direct);
    expect(old.rules.single.displayTarget, 'Browser.EXE');
    final mixed = [
      ...old.rules,
      RoutingRule('example.com', type: RoutingRuleType.domain),
      RoutingRule('192.168.1.1/24', type: RoutingRuleType.subnet),
    ];
    await store.save(mixed, fallback: RoutingAction.tunnel);
    final restored = await store.load();
    expect(restored.fallback, RoutingAction.tunnel);
    expect(restored.rules.map((r) => r.identity), mixed.map((r) => r.identity));
    expect(restored.rules.first.displayTarget, 'Browser.EXE');
    await expectLater(
      store.save([
        ...mixed,
        RoutingRule('192.168.1.99/24', type: RoutingRuleType.subnet),
      ], fallback: restored.fallback),
      throwsFormatException,
    );
    expect((await store.load()).rules, hasLength(3));
  });

  test('UDP preserves both endpoints, counters and route information', () {
    final row = parseWindowsSessions(
      '42\t10.66.0.2\t41000\t1.1.1.1\t53\tC:\\Apps\\Test.EXE\tdirect\t95\t120',
      protocol: SessionProtocol.udp,
    ).single;
    expect(row.localEndpoint, '10.66.0.2:41000');
    expect(row.endpoint, '1.1.1.1:53');
    expect(row.route(null), SessionRoute.direct);
    expect(row.route('10.66.0.2'), SessionRoute.relink);
    expect((row.sent, row.received), (95, 120));
  });

  test('Rule engine decisions reach the advanced window intact', () {
    final rows = decodeRoutedSessions([
      {
        'metadata': {
          'network': 'udp',
          'sourceIP': '198.19.0.1',
          'sourcePort': '40000',
          'destinationIP': '203.0.113.4',
          'destinationPort': '443',
          'processPath': 'app.exe',
        },
        'chains': ['DIRECT'],
        'upload': 12,
        'download': 5,
      },
    ]);
    final state = AdvancedState.fromMessage(
      AdvancedState(routedSessions: rows).toMessage(),
    );
    final session = state.routedSessions!.single;
    expect(session.route(null), SessionRoute.direct);
    expect(session.protocol, SessionProtocol.udp);
    expect(session.endpoint, '203.0.113.4:443');
  });
}
