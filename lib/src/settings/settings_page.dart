import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../platform/windows/routing_settings_store.dart';
import '../platform/windows/windows_startup.dart';
import '../localization/relink_locale.dart';
import '../ui/desktop_select.dart';
import '../ui/relink_theme.dart';
import '../updates/update_settings.dart';
import 'startup_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    this.store = const RoutingSettingsStore(),
    this.startup,
    this.mac = false,
    this.version,
    this.locale,
    this.updates,
    super.key,
  });

  final RoutingSettingsStore store;
  final StartupStore? startup;
  final bool mac;
  final String? version;
  final RelinkLocale? locale;
  final RelinkUpdates? updates;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _strictRoute = true;
  bool _loaded = false, _saving = false;
  String? _error;
  bool _savingLanguage = false, _languageError = false;

  @override
  void initState() {
    super.initState();
    if (!widget.mac) _load();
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
        setState(() => _error = tr(TextId.settingsReadFailed));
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
        setState(() => _error = tr(TextId.settingSaveFailed));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveLanguage(RelinkLocale locale, RelinkLanguage value) async {
    setState(() {
      _savingLanguage = true;
      _languageError = false;
    });
    try {
      await locale.select(value);
    } catch (_) {
      if (mounted) setState(() => _languageError = true);
    } finally {
      if (mounted) setState(() => _savingLanguage = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(tr(TextId.settings), style: const TextStyle(fontSize: 24)),
      const SizedBox(height: 12),
      if (widget.locale case final locale?) ...[
        Panel(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(child: Text(tr(TextId.language))),
              DesktopSelect<RelinkLanguage>(
                label: tr(TextId.language),
                value: locale.language,
                options: {
                  for (final language in RelinkLanguage.values)
                    language: language.label,
                },
                onChanged: _savingLanguage
                    ? null
                    : (value) => _saveLanguage(locale, value),
              ),
            ],
          ),
        ),
        if (_languageError)
          Text(
            tr(TextId.languageSaveFailed),
            style: const TextStyle(color: accent),
          ),
        const SizedBox(height: 12),
      ],
      if (!widget.mac)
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
                    Expanded(child: Text(tr(TextId.strictRouting))),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                tr(TextId.strictRoutingHelp) +
                    tr(TextId.strictRoutingVpnWarning),
                style: const TextStyle(color: muted),
              ),
              const SizedBox(height: 8),
              Text(
                tr(TextId.reconnectToApply),
                style: const TextStyle(color: muted),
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
            child: TextButton(onPressed: _load, child: Text(tr(TextId.retry))),
          ),
      ],
      if (widget.startup case final startup?) ...[
        const SizedBox(height: 12),
        StartupSettings(store: startup, mac: widget.mac),
      ],
      if ((widget.version, widget.updates) case (
        final version?,
        final updates?,
      )) ...[
        const SizedBox(height: 12),
        UpdateSettings(version: version, updates: updates),
      ],
    ],
  );
}
