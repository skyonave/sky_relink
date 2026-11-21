import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../localization/relink_strings.dart';
import '../connection/connection_page.dart';
import '../advanced/advanced_state.dart';
import '../connection/relink_log.dart';
import '../connection/tunnel_runtime.dart';
import '../platform/windows/awg_runtime.dart';
import '../platform/windows/routing_runtime.dart';
import '../platform/windows/connection_mode_store.dart';
import '../sessions/session.dart';

import '../profiles/profile.dart';
import '../profiles/profile_collection.dart';
import '../profiles/profile_store.dart';
import '../profiles/profile_import.dart';
import '../profiles/profiles_page.dart';

import '../ui/relink_theme.dart';
import '../ui/window_header.dart';
import '../localization/relink_locale.dart';
import 'preview_profiles.dart';

typedef _TunnelResolver = TunnelRuntime? Function(
  Profile profile,
  void Function(RelinkLog) log,
);

enum _Section { connection, profiles }

class RelinkApp extends StatelessWidget {
  const RelinkApp({
    this.tunnelResolver = resolveTunnel,
    this.routingResolver,
    this.profileStore,
    this.modeStore,
    this.connectOnStartup = false,
    this.locale,
    this.profileLoader = importProfiles,
    super.key,
  });

  final _TunnelResolver tunnelResolver;
  final _TunnelResolver? routingResolver;
  final ProfileStore? profileStore;
  final ConnectionModeStore? modeStore;
  final bool connectOnStartup;
  final RelinkLocale? locale;
  final ProfileLoader profileLoader;

  @override
  Widget build(BuildContext context) => switch (locale) {
    final preference? => ListenableBuilder(
      listenable: preference,
      builder: (_, _) => _app(),
    ),
    null => _app(),
  };

  Widget _app() => MaterialApp(
    title: 'Sky Relink',
    debugShowCheckedModeBanner: false,
    theme: relinkTheme(),
    locale: Locale(locale?.language.code ?? 'ru'),
    supportedLocales: const [Locale('ru'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: _ClientWindow(
      tunnelResolver,
      routingResolver,
      profileStore,
      modeStore,
      connectOnStartup,
      locale,
      profileLoader,
    ),
  );
}

class _ClientWindow extends StatefulWidget {
  const _ClientWindow(
    this.tunnelResolver,
    this.routingResolver,
    this.profileStore,
    this.modeStore,
    this.connectOnStartup,
    this.locale,
    this.profileLoader,
  );

  final _TunnelResolver tunnelResolver;
  final _TunnelResolver? routingResolver;
  final ProfileStore? profileStore;
  final ConnectionModeStore? modeStore;
  final bool connectOnStartup;
  final RelinkLocale? locale;
  final ProfileLoader profileLoader;

  @override
  State<_ClientWindow> createState() => _ClientWindowState();
}

class _ClientWindowState extends State<_ClientWindow> {
  static const _window = MethodChannel('dev.skyonet.sky_relink/window');
  late List<Profile> _profiles = widget.profileStore == null
      ? previewProfiles
      : [];
  late Profile? _selected = _profiles.firstOrNull;
  _Section _section = _Section.connection;
  ConnectionMode _mode = ConnectionMode.tunnel;
  bool _previewConnected = false;
  bool _resumeFromDirect = false;
  ConnectionCheck _check = ConnectionCheck.idle;
  Timer? _checkTimer;
  Timer? _trafficTimer;
  TunnelRuntime? _tunnel;
  Profile? _connectedProfile;
  TunnelRuntime? _connecting;
  bool _cancellingConnection = false;
  TunnelTraffic? _traffic;
  String? _error;
  bool _busy = false;
  bool _sampling = false;
  int? _handshakeMs;
  String? _installStage;
  double? _installProgress;
  final _appLogs = <RelinkLog>[];
  List<RelinkLog> _engineLogs = [];
  TunnelRuntime? _lastLogReader;
  bool _logsUnreadable = false;
  Future<void> _pendingSave = Future.value();
  Future<void> _pendingModeSave = Future.value();
  bool _loadingMode = false;
  bool _loadingProfiles = false;
  String? _buildVersion;
  List<NetworkSession> _routedSessions = [];
  bool _readingRoutedSessions = false;

  bool get _rulesAvailable =>
      (widget.routingResolver != null && _selected?.protocolId != null) ||
      canRouteProfile(_selected);

  TunnelRuntime? _resolveRuntime(Profile profile, ConnectionMode mode) =>
      mode == ConnectionMode.rules
      ? widget.routingResolver?.call(profile, _record) ??
            (canRouteProfile(profile)
                ? WindowsRoutingRuntime(_record, profile: profile)
                : null)
      : widget.tunnelResolver(profile, _record);

  Future<void> _refreshRoutedSessions() async {
    final active = _tunnel;
    if (active is! RoutedSessionSource || _readingRoutedSessions) return;
    _readingRoutedSessions = true;
    try {
      final sessions = await (active as RoutedSessionSource).routedSessions();
      if (mounted && _tunnel == active) {
        _routedSessions = sessions;
        await _publishAdvanced();
      }
    } on Exception {
      // The primary runtime owns connection health and recovery.
    } finally {
      _readingRoutedSessions = false;
    }
  }

  String? get _sessionTunnelAddress => switch (_tunnel) {
    final TunnelAddressSource source => source.tunnelAddress,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) unawaited(_loadBuildVersion());
    _appLogs.add(
      RelinkLog.now(LogSource.relink, LogLevel.info, tr(TextId.appStarted)),
    );
    _window.setMethodCallHandler((call) async {
      if (call.method == 'languageChanged') {
        widget.locale?.accept(call.arguments);
        return;
      }
      if (call.method == 'refreshAdvancedSessions') {
        await _refreshRoutedSessions();
        return;
      }
      if (call.method == 'refreshAdvancedLogs') {
        await _refreshLogs();
        return;
      }
      if (call.method != 'quitRequested') return;
      if (!_busy) {
        if (_tunnel != null) await _toggleConnection();
        await _pendingSave;
        await _pendingModeSave;
        if (mounted && _tunnel == null)
          await _window.invokeMethod<void>('exit');
      }
    });
    _loadingMode = widget.modeStore != null;
    _loadingProfiles = widget.profileStore != null;
    unawaited(_restoreStartupState());
  }

  Future<void> _restoreStartupState() async {
    final [modeLoaded, selectedLoaded] = await Future.wait([
      if (_loadingMode) _loadMode() else Future.value(false),
      if (_loadingProfiles) _loadProfiles() else Future.value(false),
    ]);
    if (mounted && widget.connectOnStartup && modeLoaded && selectedLoaded) {
      await _toggleConnection(automatic: true);
    }
  }

  Future<bool> _loadMode() async {
    try {
      final mode = await widget.modeStore!.load();
      if (mounted) setState(() => _mode = mode);
      return true;
    } catch (_) {
      _showError(TunnelError(tr(TextId.modeReadFailed)), '');
      return false;
    } finally {
      if (mounted) setState(() => _loadingMode = false);
    }
  }

  void _saveMode(ConnectionMode mode) {
    final store = widget.modeStore;
    if (store == null) return;
    _pendingModeSave = _pendingModeSave
        .then((_) => store.save(mode))
        .catchError((Object error, StackTrace stack) {
          _showError(TunnelError(tr(TextId.modeSaveFailed)), '');
        });
  }

  Future<void> _loadBuildVersion() async {
    try {
      final version = await _window.invokeMethod<String>('version');
      if (mounted && version != null) setState(() => _buildVersion = version);
    } on MissingPluginException {
      // The native Windows runner exposes the version.
    }
  }

  Future<bool> _loadProfiles() async {
    try {
      final snapshot = await widget.profileStore!.load();
      if (!mounted || snapshot == null) return false;
      final savedSelection = snapshot.profiles
          .where((profile) => profile.id == snapshot.selectedId)
          .firstOrNull;
      setState(() {
        _profiles = snapshot.profiles;
        _selected = savedSelection ?? _profiles.firstOrNull;
      });
      return savedSelection != null;
    } catch (_) {
      _showError(TunnelError(tr(TextId.profilesReadFailed)), '');
      return false;
    } finally {
      if (mounted) setState(() => _loadingProfiles = false);
    }
  }

  void _saveProfiles() {
    final store = widget.profileStore;
    if (store == null) return;
    final snapshot = (profiles: _profiles, selectedId: _selected?.id);
    _pendingSave = _pendingSave.then((_) => store.save(snapshot)).catchError((
      Object _,
    ) {
      _showError(TunnelError(tr(TextId.profilesSaveFailed)), '');
    });
  }

  void _openProfiles() => setState(() => _section = _Section.profiles);

  Future<void> _openAdvanced() async {
    try {
      unawaited(_publishAdvanced());
      await _window.invokeMethod<void>('advanced');
      unawaited(_refreshLogs());
    } on PlatformException {
      _showError(TunnelError(tr(TextId.advancedOpenFailed)), '');
    } on MissingPluginException {
      // The separate window is provided by the Windows runner.
    }
  }

  Future<void> _publishAdvanced() async {
    if (!Platform.isWindows) return;
    try {
      await _window.invokeMethod<void>(
        'setAdvancedState',
        AdvancedState(
          entries: [..._appLogs, ..._engineLogs]
            ..sort((a, b) => a.time.compareTo(b.time)),
          engineLogsUnreadable: _logsUnreadable,
          tunnelAddress: _sessionTunnelAddress,
          version: _buildVersion,
          routedSessions: _tunnel is RoutedSessionSource
              ? _routedSessions
              : null,
        ).toMessage(),
      );
    } on MissingPluginException {
      // Widget tests do not create a native window.
    } on PlatformException {
      // Diagnostics are independent of the tunnel lifecycle.
    }
  }

  void _record(RelinkLog entry) {
    if (!mounted) return;
    setState(() {
      if (_appLogs.length >= 160) _appLogs.removeAt(0);
      _appLogs.add(entry);
    });
    unawaited(_publishAdvanced());
  }

  void _log(String message, [LogLevel level = LogLevel.info]) =>
      _record(RelinkLog.now(LogSource.relink, level, message));

  Future<void> _refreshLogs([TunnelRuntime? runtime]) async {
    if (runtime != null) _lastLogReader = runtime;
    final profile = _selected;
    final reader =
        runtime ??
        _tunnel ??
        _connecting ??
        _lastLogReader ??
        (profile == null ? null : widget.tunnelResolver(profile, _record)) ??
        (Platform.isWindows ? WindowsAwgRuntime(_record) : null);
    if (reader == null) return;
    try {
      final entries = await reader.engineLogs();
      if (mounted)
        setState(() {
          _engineLogs = entries;
          _logsUnreadable = false;
        });
    } on FileSystemException {
      if (mounted) setState(() => _logsUnreadable = true);
    } finally {
      if (mounted) await _publishAdvanced();
    }
  }

  Future<void> _selectProfile(Profile profile) async {
    if (profile.id == _selected?.id ||
        _busy ||
        _loadingProfiles ||
        _loadingMode)
      return;
    final active = _tunnel;
    if (active != null) {
      final previous = _connectedProfile ?? _selected!;
      await _runTunnelOperation(() async {
        final next = _resolveRuntime(profile, _mode);
        if (next == null) throw TunnelError(tr(TextId.profileUnavailable));
        if (!await _ensureEngine(next) || !mounted) return;
        await _stopTunnel(active);
        try {
          await _startTunnel(next, profile);
          await _persistProfileSelection(profile);
          _applyProfile(profile);
        } catch (error) {
          try {
            // Never restore until the unsuccessful runtime has released its routes.
            await _stopTunnel(next);
            final restore = _resolveRuntime(previous, _mode);
            if (restore == null)
              throw StateError('Previous runtime unavailable');
            _cancellingConnection = false;
            await _startTunnel(restore, previous);
          } catch (restoreError) {
            _showError(error, tr(TextId.profileChangeFailed));
            _showError(restoreError, tr(TextId.tunnelRestoreFailed));
            throw TunnelError(tr(TextId.profileAndRestoreFailed));
          }
          _showError(error, tr(TextId.profileChangeFailed));
        }
      });
      return;
    }
    setState(() => _busy = true);
    try {
      await _persistProfileSelection(profile);
      if (mounted) _applyProfile(profile);
    } catch (_) {
      _showError(TunnelError(tr(TextId.profilesSaveFailed)), '');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _persistProfileSelection(Profile profile) async {
    await _pendingSave;
    await widget.profileStore?.save((
      profiles: _profiles,
      selectedId: profile.id,
    ));
  }

  void _applyProfile(Profile profile) {
    _checkTimer?.cancel();
    setState(() {
      _selected = profile;
      _previewConnected = false;
      _resumeFromDirect = false;
      _check = ConnectionCheck.idle;
      _handshakeMs = null;
      _error = null;
    });
  }

  Future<void> _onRefreshed(
    SubscriptionSource source,
    List<Profile> incoming,
  ) async {
    if (_busy ||
        _loadingProfiles ||
        !_profiles.any((p) => p.subscription?.id == source.id)) {
      throw ProfileImportError(tr(TextId.subscriptionLoadFailed));
    }
    final profiles = mergeProfiles(_profiles, incoming);
    final selected = profiles.where((p) => p.id == _selected?.id).firstOrNull;
    if (_tunnel != null && selected == null) {
      throw ProfileImportError(tr(TextId.activeProfileRemoved));
    }
    final next = selected ?? incoming.first;
    setState(() => _busy = true);
    try {
      await _pendingSave;
      await widget.profileStore?.save((
        profiles: profiles,
        selectedId: next.id,
      ));
      if (!mounted) return;
      setState(() {
        _profiles = profiles;
        _selected = next;
        _check = ConnectionCheck.idle;
        _handshakeMs = null;
      });
      _log(tr(TextId.subscriptionUpdated));
    } catch (_) {
      throw ProfileImportError(tr(TextId.profilesSaveFailed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onImported(List<Profile> profiles) {
    _log(tr(TextId.profilesImported, [profiles.length]));
    _checkTimer?.cancel();
    setState(() {
      _profiles = mergeProfiles(_profiles, profiles);
      _selected = profiles.first;
      _previewConnected = false;
      _resumeFromDirect = false;
      _check = ConnectionCheck.idle;
      _handshakeMs = null;
      _error = null;
      _section = _Section.connection;
    });
    _saveProfiles();
  }

  bool _canDeleteProfile(Profile profile) =>
      !_loadingProfiles &&
      !_busy &&
      (_tunnel == null || profile.id != _selected?.id);

  Future<void> _deleteProfile(Profile profile) async {
    if (!_canDeleteProfile(profile)) return;
    final remaining = _profiles.where((item) => item.id != profile.id).toList();
    if (remaining.length == _profiles.length) return;
    final wasSelected = _selected?.id == profile.id;
    final selected = wasSelected ? remaining.firstOrNull : _selected;
    final store = widget.profileStore;
    setState(() => _busy = true);
    try {
      await _pendingSave;
      if (store != null) {
        await store.save((profiles: remaining, selectedId: selected?.id));
      }
      if (!mounted) return;
      if (wasSelected) _checkTimer?.cancel();
      setState(() {
        _profiles = remaining;
        _selected = selected;
        if (wasSelected) {
          _previewConnected = false;
          _resumeFromDirect = false;
          _check = ConnectionCheck.idle;
          _handshakeMs = null;
        }
        _error = null;
      });
      _log(tr(TextId.profileRemoved));
    } catch (_) {
      _showError(TunnelError(tr(TextId.profileRemoveFailed)), '');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _ensureEngine(TunnelRuntime runtime) async {
    final state = await runtime.installState();
    if (state == EngineInstallState.installed) return true;
    if (!mounted) return false;
    final updating = state == EngineInstallState.outdated;
    final install =
        updating ||
        await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (context) => AlertDialog(
                title: Text(tr(TextId.installEngineTitle)),
                content: Text(tr(TextId.installEnginePrompt)),
                actions: [
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(tr(TextId.cancel)),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(tr(TextId.install)),
                  ),
                ],
              ),
            ) ==
            true;
    if (!install || !mounted) return false;
    setState(() {
      _installStage = updating
          ? tr(TextId.updatingComponents)
          : tr(TextId.installingComponents);
      _installProgress = 0;
    });
    _log(
      updating
          ? tr(TextId.componentUpdateStarted)
          : tr(TextId.componentInstallStarted),
    );
    try {
      await runtime.install(
        onProgress: (stage, fraction) {
          if (!mounted) return;
          setState(() {
            _installStage = stage;
            _installProgress = fraction;
          });
          _log(stage);
        },
      );
      return true;
    } finally {
      if (mounted)
        setState(() {
          _installStage = null;
          _installProgress = null;
        });
    }
  }

  void _showError(Object error, String fallback) {
    final message = switch (error) {
      TunnelError(:final message) => message,
      FormatException() => tr(TextId.invalidConfiguration),
      _ => '$fallback (${error.runtimeType})',
    };
    if (!mounted) return;
    setState(() => _error = message);
    _log(message, LogLevel.error);
  }

  Future<void> _startTunnel(TunnelRuntime runtime, Profile profile) async {
    setState(() => _connecting = runtime);
    _log(tr(TextId.startingTunnel));
    await runtime.connect(profile);
    _tunnel = runtime;
    _connectedProfile = profile;
    _log(tr(TextId.tunnelConnected));
    _trafficTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _readTraffic(runtime),
    );
    unawaited(_readTraffic(runtime));
  }

  Future<void> _stopTunnel(TunnelRuntime runtime) async {
    _log(tr(TextId.stoppingTunnel));
    await runtime.disconnect();
    _trafficTimer?.cancel();
    _tunnel = null;
    _connectedProfile = null;
    _routedSessions = [];
    _traffic = null;
    _log(tr(TextId.tunnelDisconnected));
  }

  Future<void> _runTunnelOperation(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (_cancellingConnection && error is TunnelError && error.cancelled) {
        _log(tr(TextId.connectionCancelled));
      } else {
        _showError(error, tr(TextId.tunnelChangeFailed));
      }
    } finally {
      unawaited(_refreshLogs(_tunnel ?? _connecting));
      if (mounted) {
        setState(() {
          _busy = false;
          _connecting = null;
          _cancellingConnection = false;
        });
      }
    }
  }

  void _applyMode(ConnectionMode mode) {
    _checkTimer?.cancel();
    _saveMode(mode);
    setState(() {
      _mode = mode;
      _check = ConnectionCheck.idle;
      _handshakeMs = null;
      _error = null;
    });
  }

  Future<void> _changeMode(ConnectionMode mode) async {
    if (_busy || _loadingProfiles || _loadingMode || mode == _mode) return;
    final active = _tunnel;
    final profile = _selected;
    if (profile == null || (active == null && !_resumeFromDirect)) {
      _resumeFromDirect = _previewConnected && mode == ConnectionMode.direct;
      if (mode == ConnectionMode.direct) _previewConnected = false;
      _applyMode(mode);
      return;
    }
    if (profile.protocolId == null) {
      _previewConnected = mode != ConnectionMode.direct;
      _resumeFromDirect = false;
      _applyMode(mode);
      return;
    }
    final previous = _mode;
    await _runTunnelOperation(() async {
      if (mode == ConnectionMode.direct) {
        if (active != null) await _stopTunnel(active);
        _resumeFromDirect = true;
        _applyMode(mode);
        return;
      }

      final next = _resolveRuntime(profile, mode);
      if (next == null) {
        throw TunnelError(tr(TextId.modeUnavailable));
      }
      if (!await _ensureEngine(next) || !mounted) return;
      if (active != null) await _stopTunnel(active);
      try {
        await _startTunnel(next, profile);
        _resumeFromDirect = false;
        _applyMode(mode);
      } catch (error) {
        if (active == null || !mounted) rethrow;
        try {
          await next.disconnect();
          final restore = _resolveRuntime(profile, previous);
          if (restore == null) throw StateError('Previous runtime unavailable');
          _cancellingConnection = false;
          await _startTunnel(restore, profile);
        } catch (restoreError) {
          _showError(error, tr(TextId.modeChangeFailed));
          _showError(restoreError, tr(TextId.tunnelRestoreFailed));
          throw TunnelError(tr(TextId.modeAndRestoreFailed));
        }
        _showError(error, tr(TextId.modeChangeFailed));
      }
    });
  }

  Future<void> _toggleConnection({bool automatic = false}) async {
    if (_busy ||
        automatic && (_mode == ConnectionMode.direct || _tunnel != null)) {
      return;
    }
    final profile = _selected;
    if (profile == null) return;
    if (profile.protocolId == null) {
      if (automatic) return;
      setState(() => _previewConnected = !_previewConnected);
      return;
    }
    final active = _tunnel;
    final runtime = active ?? _resolveRuntime(profile, _mode);
    if (runtime == null) {
      setState(() => _error = tr(TextId.profileUnavailable));
      return;
    }
    await _runTunnelOperation(() async {
      if (active != null) {
        await _stopTunnel(active);
      } else {
        final ready = automatic
            ? await runtime.installState() == EngineInstallState.installed
            : await _ensureEngine(runtime);
        if (automatic && !ready) {
          throw TunnelError(tr(TextId.startupConnectSkipped));
        }
        if (ready && mounted) await _startTunnel(runtime, profile);
      }
    });
  }

  Future<void> _cancelConnection() async {
    final runtime = _connecting;
    if (runtime == null || _cancellingConnection) return;
    setState(() => _cancellingConnection = true);
    try {
      await runtime.cancelConnect();
    } catch (error) {
      _showError(error, tr(TextId.cancelConnectFailed));
    }
  }

  Future<void> _readTraffic(TunnelRuntime runtime) async {
    if (_sampling) return;
    _sampling = true;
    try {
      final traffic = await runtime.traffic();
      if (mounted && _tunnel == runtime) setState(() => _traffic = traffic);
    } catch (error) {
      if (mounted && _tunnel == runtime && !_busy) {
        _log(tr(TextId.tunnelStoppedRecovery), LogLevel.warning);
        await _toggleConnection();
        if (_tunnel == null && _error == null) {
          _showError(error, tr(TextId.tunnelLost));
        }
      }
    } finally {
      _sampling = false;
    }
  }

  Future<void> _runCheck() async {
    if (_busy || _check == ConnectionCheck.running) return;
    final profile = _selected;
    if (profile == null) return;
    if (profile.protocolId == null) {
      setState(() => _check = ConnectionCheck.running);
      _checkTimer = Timer(const Duration(milliseconds: 600), () {
        setState(() => _check = ConnectionCheck.passed);
      });
      return;
    }
    final runtime = _tunnel ?? _resolveRuntime(profile, _mode);
    if (runtime == null) {
      _showError(TunnelError(tr(TextId.profileCheckUnavailable)), '');
      return;
    }
    setState(() {
      _busy = true;
      _check = ConnectionCheck.running;
      _error = null;
      _handshakeMs = null;
    });
    try {
      if (_tunnel == null && !await _ensureEngine(runtime)) return;
      _log(tr(TextId.checkStarted));
      _handshakeMs = await runtime.check(profile, connected: _tunnel != null);
      _check = ConnectionCheck.passed;
      _log(tr(TextId.checkFinished));
    } catch (error) {
      _showError(error, tr(TextId.checkFailed));
    } finally {
      unawaited(_refreshLogs(runtime));
      if (mounted)
        setState(() {
          if (_check == ConnectionCheck.running) _check = ConnectionCheck.idle;
          _busy = false;
        });
    }
  }

  @override
  void dispose() {
    _checkTimer?.cancel();
    _trafficTimer?.cancel();
    _window.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const WindowHeader(),
              const Divider(),
              ColoredBox(
                color: chrome,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SectionButton(
                          label: tr(TextId.connection),
                          icon: Icons.power_settings_new,
                          selected: _section == _Section.connection,
                          onPressed: () =>
                              setState(() => _section = _Section.connection),
                        ),
                        const SizedBox(width: 6),
                        _SectionButton(
                          label: tr(TextId.profiles),
                          icon: Icons.dns_outlined,
                          selected: _section == _Section.profiles,
                          onPressed: _openProfiles,
                        ),
                        if (Platform.isWindows) ...[
                          const SizedBox(width: 6),
                          _SectionButton(
                            label: tr(TextId.advanced),
                            icon: Icons.more_horiz,
                            selected: false,
                            onPressed: _openAdvanced,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(),
              Expanded(
                child: ListView(
                  key: ValueKey(_section),
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_section == _Section.profiles)
                      ProfilesPage(
                        profiles: _profiles,
                        selectedId: _selected?.id,
                        canDelete: _canDeleteProfile,
                        onDeleted: _deleteProfile,
                        error: _error,
                        onSelected: _selectProfile,
                        onImported: _onImported,
                        onRefreshed: _onRefreshed,
                        loader: widget.profileLoader,
                        canRefresh:
                            !_busy && !_loadingProfiles && !_loadingMode,
                        installationId: widget.profileStore?.installationId,
                        canImport:
                            !_busy && !_loadingProfiles && _tunnel == null,
                      )
                    else
                      ConnectionPage(
                        profile: _selected,
                        profiles: [
                          for (final profile in _profiles)
                            if (profile.subscription?.id ==
                                _selected?.subscription?.id)
                              profile,
                        ],
                        onSelected: _selectProfile,
                        mode: _mode,
                        modeLoading: _loadingMode,
                        rulesAvailable: _rulesAvailable,
                        onMode: _changeMode,
                        connected: _tunnel != null || _previewConnected,
                        busy: _busy || _loadingProfiles || _loadingMode,
                        connecting: _connecting != null,
                        onCancelConnection: _cancellingConnection
                            ? null
                            : _cancelConnection,
                        error: _error,
                        traffic: _traffic,
                        check: _check,
                        handshakeMs: _handshakeMs,
                        installStage: _installStage,
                        installProgress: _installProgress,
                        onCheck: _runCheck,
                        onToggleConnection: _toggleConnection,
                        onChooseProfile: _openProfiles,
                      ),
                  ],
                ),
              ),
              const Divider(),
              if (_buildVersion case final version?)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(
                    'v$version',
                    style: const TextStyle(fontSize: 14, color: muted),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SectionButton extends StatelessWidget {
  const _SectionButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: TextButton(
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: selected ? accent : muted),
          const SizedBox(width: 6),
          Text(label),
        ],
      ),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        minimumSize: const Size(0, 32),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        foregroundColor: selected ? foreground : muted,
        backgroundColor: selected ? raised : Colors.transparent,
        textStyle: controlTextStyle.copyWith(fontSize: 14),
      ),
    ),
  );
}
