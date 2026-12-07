import 'dart:async';
import 'dart:io';

import '../platform/windows/routing_rule_store.dart';
import '../platform/native/mac_startup.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../localization/relink_strings.dart';
import '../connection/logs_page.dart';
import '../platform/windows/session_monitor.dart';
import '../sessions/sessions_page.dart';
import '../routing/routing_page.dart';
import '../settings/settings_page.dart';
import '../platform/windows/windows_startup.dart';
import '../ui/relink_theme.dart';
import '../ui/window_header.dart';
import '../updates/update_settings.dart';
import '../localization/relink_locale.dart';
import 'advanced_state.dart';

class AdvancedApp extends StatelessWidget {
  const AdvancedApp({
    this.locale,
    this.rules = const RoutingRuleStore(),
    super.key,
  });
  final RoutingRuleStore rules;
  final RelinkLocale? locale;

  @override
  Widget build(BuildContext context) => switch (locale) {
    final preference? => ListenableBuilder(
      listenable: preference,
      builder: (_, _) => _app(),
    ),
    null => _app(),
  };

  Widget _app() => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: tr(TextId.advancedTitle),
    theme: relinkTheme(),
    locale: Locale(locale?.language.code ?? 'ru'),
    supportedLocales: const [Locale('ru'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: _AdvancedWindow(locale: locale, rules: rules),
  );
}

enum _Page {
  settings(TextId.settings, Icons.settings_outlined),
  sessions(TextId.sessions, Icons.swap_horiz),
  logs(TextId.logs, Icons.receipt_long_outlined),
  routing(TextId.routing, Icons.alt_route);

  const _Page(this.text, this.icon);
  final TextId text;
  String get label => tr(text);
  final IconData icon;
}

class _AdvancedWindow extends StatefulWidget {
  const _AdvancedWindow({this.locale, required this.rules});
  final RoutingRuleStore rules;
  final RelinkLocale? locale;

  @override
  State<_AdvancedWindow> createState() => _AdvancedWindowState();
}

class _AdvancedWindowState extends State<_AdvancedWindow> {
  static const _window = MethodChannel('dev.skyonet.sky_relink/window');
  _Page _page = _Page.settings;
  AdvancedState _state = const AdvancedState();
  final _updates = RelinkUpdates();
  Timer? _timer;
  bool _visible = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _window.setMethodCallHandler((call) async {
      if (call.method == 'advancedVisibility') {
        _setVisible(call.arguments == true);
      } else if (call.method == 'languageChanged') {
        widget.locale?.accept(call.arguments);
      }
    });
    unawaited(_loadVisibility());
  }

  Future<void> _loadVisibility() async {
    try {
      final visible = await _window.invokeMethod<bool>('advancedVisible');
      if (mounted) _setVisible(visible == true);
    } on PlatformException {
      // Initial visibility is provided by the native window.
    } on MissingPluginException {
      if (mounted) _setVisible(true);
    }
  }

  void _setVisible(bool visible) {
    if (!mounted || _visible == visible) return;
    setState(() => _visible = visible);
    _timer?.cancel();
    if (visible) {
      unawaited(_refresh());
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    }
  }

  Future<void> _refresh({bool refreshLogs = false}) async {
    if (_reading || !_visible) return;
    _reading = true;
    try {
      if (refreshLogs || (Platform.isMacOS && _page == _Page.logs))
        await _window.invokeMethod<void>('refreshAdvancedLogs');
      if (_page == _Page.sessions)
        await _window.invokeMethod<void>('refreshAdvancedSessions');
      final snapshot = await _window.invokeMapMethod<Object?, Object?>(
        'advancedState',
      );
      if (mounted) setState(() => _state = AdvancedState.fromMessage(snapshot));
    } on PlatformException {
      // A diagnostics read cannot affect the primary window.
    } on MissingPluginException {
      // Widget tests can run without the native bridge.
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _updates.dispose();
    _window.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: !_visible
        ? const SizedBox.shrink()
        : SafeArea(
            child: Column(
              children: [
                if (!Platform.isMacOS) ...[
                  const WindowHeader(advanced: true),
                  const Divider(),
                ],
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 212,
                        child: Material(
                          color: chrome,
                          child: ListView(
                            padding: const EdgeInsets.all(12),
                            children: [
                              for (final page in _Page.values)
                                ListTile(
                                  dense: true,
                                  minLeadingWidth: 17,
                                  horizontalTitleGap: 10,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  leading: Icon(page.icon, size: 17),
                                  title: Text(
                                    page.label,
                                    style: const TextStyle(fontSize: 18),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  selected: page == _page,
                                  selectedTileColor: raised,
                                  onTap: () {
                                    setState(() => _page = page);
                                    if (page == _Page.logs)
                                      unawaited(_refresh(refreshLogs: true));
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                      const VerticalDivider(width: 1, color: border),
                      Expanded(
                        child: _page == _Page.logs
                            ? Padding(
                                padding: const EdgeInsets.all(20),
                                child: LogsPage(
                                  entries: _state.entries,
                                  engineLogsUnreadable:
                                      _state.engineLogsUnreadable,
                                  onRefresh: () =>
                                      unawaited(_refresh(refreshLogs: true)),
                                ),
                              )
                            : ListView(
                                key: ValueKey(_page),
                                padding: const EdgeInsets.all(20),
                                children: [
                                  switch (_page) {
                                    _Page.settings => SettingsPage(
                                      locale: widget.locale,
                                      version: _state.version,
                                      updates: _updates,
                                      startup: Platform.isMacOS
                                          ? const MacStartup()
                                          : const WindowsStartup(),
                                      mac: Platform.isMacOS,
                                    ),
                                    _Page.sessions => SessionsPage(
                                      read: readWindowsSessions,
                                      watchUdp: watchWindowsUdpSessions,
                                      routedSessions:
                                          _state.routedSessions ??
                                          (Platform.isMacOS ? const [] : null),
                                      tunnelAddress: _state.tunnelAddress,
                                    ),
                                    _Page.logs => const SizedBox.shrink(),
                                    _Page.routing => RoutingPage(
                                      store: widget.rules,
                                    ),
                                  },
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
  );
}
