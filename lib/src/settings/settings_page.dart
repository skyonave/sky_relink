import 'package:flutter/material.dart';

import '../platform/windows/routing_settings_store.dart';
import '../platform/windows/windows_startup.dart';
import '../ui/relink_theme.dart';
import 'startup_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    this.store = const RoutingSettingsStore(),
    this.startup,
    this.version,
    super.key,
  });

  final RoutingSettingsStore store;
  final WindowsStartup? startup;
  final String? version;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _strictRoute = true;
  bool _loaded = false, _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await widget.store.loadStrictRoute();
      if (mounted) {
        setState(() {
          _strictRoute = value;
          _loaded = true;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Не удалось прочитать настройки.');
      }
    }
  }

  Future<void> _save(bool value) async {
    if (!_loaded || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.saveStrictRoute(value);
      if (mounted) setState(() => _strictRoute = value);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Не удалось сохранить настройку.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Настройки', style: TextStyle(fontSize: 24)),
      const SizedBox(height: 12),
      Panel(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: !_loaded || _saving ? null : () => _save(!_strictRoute),
              child: Row(
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: _loaded
                        ? Checkbox(
                            value: _strictRoute,
                            onChanged: _saving
                                ? null
                                : (value) => _save(value ?? false),
                          )
                        : null,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Строгая маршрутизация')),
                ],
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Для прокси-подключений и режима «Правила» ограничивает DNS через другие адаптеры. '
              'Может мешать работе OpenVPN и других VPN.',
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 8),
            const Text(
              'Изменение применяется после переподключения.',
              style: TextStyle(color: muted),
            ),
          ],
        ),
      ),
      if (_error case final message?) ...[
        const SizedBox(height: 12),
        Text(message, style: const TextStyle(color: accent)),
        if (!_loaded)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: _load, child: const Text('Повторить')),
          ),
      ],
      if (widget.startup case final startup?) ...[
        const SizedBox(height: 12),
        StartupSettings(store: startup),
      ],
      if (widget.version case final version?) ...[
        const SizedBox(height: 16),
        Text('Sky Relink $version', style: const TextStyle(color: muted)),
      ],
    ],
  );
}
