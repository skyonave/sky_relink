import 'dart:io';

import '../localization/relink_strings.dart';
import '../sessions/session.dart';

enum RoutingAction {
  direct(TextId.directRoute, 'DIRECT'),
  tunnel(TextId.vpnRoute, 'Relink');

  const RoutingAction(this.text, this.outbound);
  final TextId text;
  final String outbound;
  String get label => tr(text);

  RoutingAction get opposite => switch (this) {
    direct => tunnel,
    tunnel => direct,
  };
}

enum RoutingRuleType { process, domain, subnet }

final class RoutingRule {
  factory RoutingRule(
    String input, {
    RoutingRuleType type = RoutingRuleType.process,
    bool macProcess = false,
  }) {
    final target = switch (type) {
      RoutingRuleType.process =>
        macProcess ? _macProcess(input) : _process(input),
      RoutingRuleType.domain => _domain(input),
      RoutingRuleType.subnet => _subnet(input),
    };
    return RoutingRule._(
      type,
      target,
      type == RoutingRuleType.process ? input.trim() : target,
      macProcess,
    );
  }

  const RoutingRule._(
    this.type,
    this.target,
    this.displayTarget,
    this.macProcess,
  );
  final bool macProcess;

  final RoutingRuleType type;
  final String target, displayTarget;
  (RoutingRuleType, String) get identity => (type, target);

  bool get isProcessPath =>
      type == RoutingRuleType.process &&
      (target.contains('\\') || target.startsWith('/'));

  String toNative(RoutingAction action) {
    final nativeType = switch (type) {
      RoutingRuleType.process =>
        isProcessPath ? 'PROCESS-PATH' : 'PROCESS-NAME',
      RoutingRuleType.domain => 'DOMAIN-SUFFIX',
      RoutingRuleType.subnet => target.contains(':') ? 'IP-CIDR6' : 'IP-CIDR',
    };
    return '$nativeType,$target,${action.outbound}';
  }
}

String _macProcess(String input) {
  final name = input.trim();
  if (name.isEmpty ||
      name.length > 1024 ||
      name.contains(RegExp(r'[,\\\x00-\x1f\x7f]')) ||
      (name.contains('/') && !name.startsWith('/')) ||
      name.endsWith('/') ||
      name.split('/').any((part) => part == '.' || part == '..') ||
      name.endsWith('.app')) {
    throw const FormatException(
      'Expected a process name or absolute executable path',
    );
  }
  return name;
}

String _process(String input) {
  final target = normalizeProcess(input);
  final isPath = target.contains('\\');
  if (target.length > 1024 ||
      !target.endsWith('.exe') ||
      target.contains(RegExp(r'[,\x00-\x1f\x7f]')) ||
      isPath &&
          !RegExp(r'^(?:[a-z]:\\|\\\\[^\\]+\\[^\\]+\\)').hasMatch(target) ||
      !isPath && target.contains(':')) {
    throw const FormatException('Expected an executable name or absolute path');
  }
  return target;
}

String _domain(String input) {
  final domain = input.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  final labels = domain.split('.');
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  if (domain.length > 253 ||
      !RegExp(r'[a-z]').hasMatch(labels.last) ||
      labels.any((part) => !label.hasMatch(part))) {
    throw const FormatException('Expected a domain name');
  }
  return domain;
}

String _subnet(String input) {
  final parts = input.trim().split('/');
  final address = InternetAddress.tryParse(parts.first);
  if (parts.length > 2 || address == null || parts.first.contains('%')) {
    throw const FormatException('Expected an IP address or CIDR network');
  }
  final bytes = address.rawAddress;
  final bits = bytes.length * 8;
  final prefix = parts.length == 1 ? bits : int.tryParse(parts.last, radix: 10);
  if (prefix == null ||
      prefix < 0 ||
      prefix > bits ||
      parts.length == 2 && !RegExp(r'^[0-9]{1,3}$').hasMatch(parts.last)) {
    throw const FormatException('Invalid CIDR prefix');
  }
  for (var i = 0; i < bytes.length; i++) {
    final keep = (prefix - i * 8).clamp(0, 8);
    bytes[i] &= (0xff << (8 - keep)) & 0xff;
  }
  return '${InternetAddress.fromRawAddress(bytes).address}/$prefix';
}

List<String> buildRoutingRules(
  List<RoutingRule> rules, {
  RoutingAction fallback = RoutingAction.tunnel,
}) {
  final exception = fallback.opposite;
  return [
    for (final rule in rules.where((item) => item.isProcessPath))
      rule.toNative(exception),
    for (final rule in rules.where(
      (item) => item.type == RoutingRuleType.process && !item.isProcessPath,
    ))
      rule.toNative(exception),
    for (final rule in rules.where(
      (item) => item.type == RoutingRuleType.domain,
    ))
      rule.toNative(exception),
    for (final rule in rules.where(
      (item) => item.type == RoutingRuleType.subnet,
    ))
      rule.toNative(exception),
    'MATCH,${fallback.outbound}',
  ];
}
