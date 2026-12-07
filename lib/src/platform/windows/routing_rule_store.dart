import 'dart:convert';
import 'dart:io';

import '../../routing/routing_rules.dart';

const maxRoutingRules = 64;

final class RoutingRuleStore {
  const RoutingRuleStore({File? file, this.mac = false}) : _override = file;

  final File? _override;
  final bool mac;
  static Future<void> _pendingWrite = Future.value();

  File get _file {
    if (_override case final file?) return file;
    final directory = Platform.environment['LOCALAPPDATA'];
    if (directory == null) {
      throw StateError('Local application data unavailable');
    }
    return File('$directory\\SkyRelink\\process-rules.json');
  }

  Future<({List<RoutingRule> rules, RoutingAction fallback})> load() async {
    await _pendingWrite;
    final file = _file;
    if (!await file.exists()) {
      return (rules: <RoutingRule>[], fallback: RoutingAction.tunnel);
    }
    if (await file.length() > 128 * 1024) {
      throw const FormatException('Rule file too large');
    }
    final data = jsonDecode(await file.readAsString());
    final fallback = data is List
        ? RoutingAction.tunnel
        : RoutingAction.values.byName(data['fallback'] as String);
    final entries = data is List
        ? data
        : (data['exceptions'] ?? data['rules']) as List;
    final rules = <RoutingRule>[];
    for (final entry in entries) {
      if (entry is String) {
        rules.add(RoutingRule(entry, macProcess: mac));
      } else if (entry['type'] case final String type) {
        rules.add(
          RoutingRule(
            entry['target'] as String,
            type: RoutingRuleType.values.byName(type),
            macProcess: mac && type == 'process',
          ),
        );
      } else if (entry['action'] == fallback.opposite.name) {
        rules.add(RoutingRule(entry['target'] as String));
      }
    }
    return (rules: rules, fallback: fallback);
  }

  Future<void> save(
    List<RoutingRule> rules, {
    required RoutingAction fallback,
  }) {
    final write = _pendingWrite.then((_) => _save(rules, fallback));
    _pendingWrite = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<void> _save(List<RoutingRule> rules, RoutingAction fallback) async {
    if (rules.length > maxRoutingRules ||
        rules.map((rule) => rule.identity).toSet().length != rules.length) {
      throw const FormatException('Too many rules or duplicate exceptions');
    }
    final file = _file;
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'fallback': fallback.name,
          'exceptions': [
            for (final rule in rules)
              if (rule.type == RoutingRuleType.process && !rule.macProcess)
                rule.displayTarget
              else
                {'type': rule.type.name, 'target': rule.target},
          ],
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
