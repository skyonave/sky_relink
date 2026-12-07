import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../platform/windows/routing_rule_store.dart';
import '../platform/windows/session_monitor.dart';
import '../sessions/session.dart';
import '../ui/desktop_select.dart';
import '../ui/relink_theme.dart';
import 'routing_rules.dart';

const _typeLabels = {
  RoutingRuleType.process: TextId.appRule,
  RoutingRuleType.domain: TextId.domainRule,
  RoutingRuleType.subnet: TextId.subnetRule,
};

class RoutingPage extends StatefulWidget {
  const RoutingPage({this.store = const RoutingRuleStore(), super.key});

  final RoutingRuleStore store;

  @override
  State<RoutingPage> createState() => _RoutingPageState();
}

class _RoutingPageState extends State<RoutingPage> {
  List<RoutingRule> _rules = [];
  RoutingAction _fallback = RoutingAction.tunnel;
  bool _loading = true, _loaded = false, _saving = false;
  String? _error;
  bool get _canEdit => _loaded && !_saving;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final routing = await widget.store.load();
      _rules = routing.rules;
      _fallback = routing.fallback;
      _loaded = true;
      _error = null;
    } catch (_) {
      _error = tr(TextId.rulesLoadFailed);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(List<RoutingRule> rules, {RoutingAction? fallback}) async {
    if (!_canEdit) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final nextFallback = fallback ?? _fallback;
      await widget.store.save(rules, fallback: nextFallback);
      if (mounted) {
        setState(() {
          _rules = rules;
          _fallback = nextFallback;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = tr(TextId.rulesSaveFailed));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([RoutingRule? old]) async {
    final rule = await showDialog<RoutingRule>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RuleDialog(
        old: old,
        action: _fallback.opposite,
        others: _rules.where((item) => item != old).toList(),
      ),
    );
    if (rule == null || !mounted) return;
    await _save([
      for (final item in _rules) item == old ? rule : item,
      if (old == null) rule,
    ]);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              tr(TextId.routing),
              style: const TextStyle(fontSize: 24),
            ),
          ),
          OutlinedButton.icon(
            onPressed: !_canEdit || _rules.length >= maxRoutingRules
                ? null
                : _edit,
            icon: const Icon(Icons.add, size: 17),
            label: Text(tr(TextId.addException)),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Panel(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(child: Text(tr(TextId.defaultRoute))),
            DesktopSelect<RoutingAction>(
              label: tr(TextId.defaultRoute),
              value: _fallback,
              width: 164,
              options: {
                RoutingAction.direct: tr(TextId.everythingDirect),
                RoutingAction.tunnel: tr(TextId.everythingViaVpn),
              },
              onChanged: !_canEdit
                  ? null
                  : (value) => _save(_rules, fallback: value),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Text(
        tr(TextId.exceptionsReconnect, [
          _fallback.opposite.label.toLowerCase(),
        ]),
        style: const TextStyle(color: muted),
      ),
      const SizedBox(height: 12),
      if (_error case final message?)
        Text(message, style: const TextStyle(color: accent)),
      if (!_loading && !_loaded)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              setState(() => _loading = true);
              _load();
            },
            child: Text(tr(TextId.retry)),
          ),
        ),
      if (_loaded && _rules.isEmpty)
        Text(tr(TextId.noExceptions), style: const TextStyle(color: muted)),
      if (_rules.isNotEmpty)
        Panel(
          child: Column(
            children: [
              for (final (index, rule) in _rules.indexed) ...[
                if (index > 0) const Divider(),
                ListTile(
                  dense: true,
                  title: Text(
                    rule.displayTarget,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${tr(_typeLabels[rule.type]!)} · ${_fallback.opposite.label}',
                  ),
                  onTap: _saving ? null : () => _edit(rule),
                  trailing: IconButton(
                    tooltip: tr(TextId.deleteException),
                    onPressed: _saving
                        ? null
                        : () => _save(
                            _rules.where((item) => item != rule).toList(),
                          ),
                    icon: const Icon(Icons.delete_outline, size: 17),
                  ),
                ),
              ],
            ],
          ),
        ),
    ],
  );
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({
    required this.old,
    required this.others,
    required this.action,
  });
  final RoutingRule? old;
  final List<RoutingRule> others;
  final RoutingAction action;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late final _input = TextEditingController(text: widget.old?.displayTarget);
  late var _type = widget.old?.type ?? RoutingRuleType.process;
  List<String> _processes = const [];
  bool _loading = false, _unavailable = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_type == RoutingRuleType.process) unawaited(_loadProcesses());
  }

  Future<void> _loadProcesses() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final processes = Platform.isMacOS
          ? await const MethodChannel('dev.skyonet.sky_relink/window')
                    .invokeListMethod<String>('processes') ??
                <String>[]
          : await readWindowsUserProcesses();
      if (mounted) {
        setState(() {
          _processes = processes;
          _unavailable = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _unavailable = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _confirm() {
    try {
      final rule = RoutingRule(
        _input.text,
        type: _type,
        macProcess: Platform.isMacOS && _type == RoutingRuleType.process,
      );
      if (widget.others.any((item) => item.identity == rule.identity)) {
        setState(() => _error = tr(TextId.duplicateException));
        return;
      }
      Navigator.of(context).pop(rule);
    } on FormatException {
      setState(() {
        _error = switch (_type) {
          RoutingRuleType.process => tr(
            Platform.isMacOS ? TextId.macProcess : TextId.invalidProcessRule,
          ),
          RoutingRuleType.domain => tr(TextId.invalidDomainRule),
          RoutingRuleType.subnet => tr(TextId.invalidSubnetRule),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isProcess = _type == RoutingRuleType.process;
    final query = isProcess
        ? normalizeProcess(_input.text)
        : _input.text.trim();
    final filtered = isProcess
        ? _processes
              .where((path) => normalizeProcess(path).contains(query))
              .toList()
        : const <String>[];
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 510,
        height: isProcess ? 426 : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: isProcess ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.old == null
                          ? tr(TextId.newException)
                          : tr(TextId.exception),
                      style: const TextStyle(fontSize: 22),
                    ),
                  ),
                  IconButton(
                    tooltip: tr(TextId.close),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: DesktopSelect<RoutingRuleType>(
                  label: tr(TextId.exceptionType),
                  value: _type,
                  options: {
                    for (final entry in _typeLabels.entries)
                      entry.key: tr(entry.value),
                  },
                  width: 178,
                  onChanged: (value) {
                    if (value == _type) return;
                    setState(() {
                      _type = value;
                      _input.clear();
                      _error = null;
                    });
                    if (value == RoutingRuleType.process) {
                      unawaited(_loadProcesses());
                    }
                  },
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _input,
                autofocus: true,
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _confirm(),
                decoration: InputDecoration(
                  hintText: switch (_type) {
                    RoutingRuleType.process => tr(
                      Platform.isMacOS
                          ? TextId.macProcess
                          : TextId.searchProcess,
                    ),
                    RoutingRuleType.domain => 'example.com',
                    RoutingRuleType.subnet => tr(TextId.cidrExamples),
                  },
                  prefixIcon: isProcess
                      ? const Icon(Icons.search, size: 17)
                      : null,
                  errorText: _error,
                ),
              ),
              const SizedBox(height: 8),
              if (isProcess) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr(TextId.runningProcesses),
                        style: const TextStyle(color: muted),
                      ),
                    ),
                    IconButton(
                      tooltip: tr(TextId.refreshList),
                      onPressed: _loading ? null : _loadProcesses,
                      icon: const Icon(Icons.refresh, size: 17),
                    ),
                  ],
                ),
                Expanded(
                  child: Panel(
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              _loading
                                  ? tr(TextId.readingProcesses)
                                  : _unavailable
                                  ? tr(TextId.processListUnavailable)
                                  : tr(TextId.noMatchingProcesses),
                              style: const TextStyle(color: muted),
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (context, index) {
                              final path = filtered[index];
                              final name = path
                                  .split(Platform.pathSeparator)
                                  .last;
                              return ListTile(
                                dense: true,
                                leading: const Icon(
                                  Icons.apps_outlined,
                                  size: 16,
                                ),
                                title: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  path,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                selected: query == normalizeProcess(path),
                                selectedTileColor: raised,
                                onTap: () {
                                  _input.text = path;
                                  setState(() => _error = null);
                                },
                              );
                            },
                          ),
                  ),
                ),
              ] else
                Text(
                  _type == RoutingRuleType.domain
                      ? tr(TextId.domainRuleHelp)
                      : tr(TextId.subnetRuleHelp),
                  style: const TextStyle(color: muted),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.action.label,
                      style: const TextStyle(color: accent),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(tr(TextId.cancel)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: query.isEmpty ? null : _confirm,
                    child: Text(tr(TextId.save)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
