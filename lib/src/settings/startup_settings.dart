import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../platform/windows/windows_startup.dart';
import '../ui/relink_theme.dart';

class StartupSettings extends StatefulWidget {
  const StartupSettings({required this.store, this.mac = false, super.key});

  final StartupStore store;
  final bool mac;

  @override
  State<StartupSettings> createState() => _StartupSettingsState();
}

class _StartupSettingsState extends State<StartupSettings> {
  StartupRegistration? _registration;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final registration = await widget.store.load();
      if (mounted) setState(() => _registration = registration);
    } catch (_) {
      if (mounted) setState(() => _error = tr(TextId.startupReadFailed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(StartupOptions options) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.save(options);
      final registration = await widget.store.load();
      if (mounted) setState(() => _registration = registration);
    } catch (_) {
      if (mounted) setState(() => _error = tr(TextId.startupSaveFailed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options =
        _registration?.options ?? (enabled: false, tray: false, connect: false);
    final editable = !_busy && _registration != null;
    return Panel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4),
            child: Text(
              tr(widget.mac ? TextId.macStartup : TextId.windowsStartup),
              style: const TextStyle(fontSize: 18),
            ),
          ),
          CheckboxListTile(
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              tr(widget.mac ? TextId.macLogin : TextId.launchOnSignIn),
            ),
            subtitle: Text(
              tr(
                widget.mac
                    ? TextId.macLoginHelp
                    : TextId.windowsAdministratorPrompt,
              ),
            ),
            value: options.enabled,
            onChanged: editable
                ? (value) => _save((
                    enabled: value!,
                    tray: options.tray,
                    connect: options.connect,
                  ))
                : null,
          ),
          CheckboxListTile(
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(tr(widget.mac ? TextId.macTray : TextId.launchInTray)),
            value: options.tray,
            onChanged: editable && options.enabled
                ? (value) => _save((
                    enabled: true,
                    tray: value!,
                    connect: options.connect,
                  ))
                : null,
          ),
          CheckboxListTile(
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(tr(TextId.connectLastProfile)),
            value: options.connect,
            onChanged: editable && options.enabled
                ? (value) => _save((
                    enabled: true,
                    tray: options.tray,
                    connect: value!,
                  ))
                : null,
          ),
          if (_registration?.currentBuild == false) ...[
            Text(tr(TextId.startupDifferentBuild)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: editable ? () => _save(options) : null,
                child: Text(tr(TextId.useCurrentBuild)),
              ),
            ),
          ],
          if (_error case final error?)
            Text(error, style: const TextStyle(color: accent)),
          if (!_busy && _registration == null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  setState(() {
                    _busy = true;
                    _error = null;
                  });
                  _load();
                },
                child: Text(tr(TextId.retry)),
              ),
            ),
        ],
      ),
    );
  }
}
