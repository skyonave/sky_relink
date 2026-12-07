import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../ui/relink_theme.dart';
import 'github_releases.dart';
import 'install_update.dart';

class RelinkUpdates extends ChangeNotifier {
  RelinkUpdates({
    this.checkRelease = checkRelinkUpdate,
    this.installRelease = installRelinkUpdate,
  });

  final Future<RelinkRelease?> Function(String version) checkRelease;
  final Future<void> Function(RelinkRelease release, UpdateProgress progress)
  installRelease;

  RelinkRelease? _release;
  UpdatePhase? _phase;
  double? _progress;
  TextId? _status;
  int? _errorCode;
  bool _checking = false, _disposed = false;

  bool get _busy => _checking || _phase != null;

  Future<void> _check(String version) async {
    if (_busy) return;
    _checking = true;
    _release = null;
    _status = null;
    _errorCode = null;
    _changed();
    try {
      _release = await checkRelease(version);
      if (_release == null) _status = TextId.relinkNoUpdate;
    } catch (_) {
      _status = TextId.relinkUpdateCheckFailed;
    } finally {
      _checking = false;
      _changed();
    }
  }

  Future<void> _install(RelinkRelease release) async {
    if (_busy) return;
    _phase = UpdatePhase.preparing;
    _status = null;
    _errorCode = null;
    _changed();
    try {
      await installRelease(release, (phase, [progress]) {
        if (_phase != phase || _progress != progress) {
          _phase = phase;
          _progress = progress;
          _changed();
        }
      });
      if (!release.installer.endsWith('.dmg')) _release = null;
    } on UpdateInstallException catch (error) {
      _status = error.code == 170
          ? TextId.relinkUpdateBusy
          : TextId.relinkUpdateErrorCode;
      _errorCode = error.code;
    } catch (_) {
      _status = _phase == UpdatePhase.downloading
          ? TextId.relinkUpdateDownloadFailed
          : TextId.relinkUpdateInstallFailed;
    } finally {
      _phase = null;
      _progress = null;
      _changed();
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class UpdateSettings extends StatelessWidget {
  const UpdateSettings({
    required this.version,
    required this.updates,
    super.key,
  });

  final String version;
  final RelinkUpdates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) => Panel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr(TextId.relinkUpdates)),
          const SizedBox(height: 4),
          Text(
            tr(TextId.relinkCurrentVersion, [version]),
            style: const TextStyle(color: muted),
          ),
          if (updates._release case final release?) ...[
            const SizedBox(height: 8),
            Text(
              tr(TextId.relinkUpdateAvailable, [release.tag]),
              style: const TextStyle(color: accent),
            ),
            if (release.installer.endsWith('.dmg')) ...[
              Text(tr(TextId.macUpdateHelp)),
              SelectableText('SHA-256  ${release.digest}'),
            ],
          ],
          if (updates._status case final status?) ...[
            const SizedBox(height: 8),
            Text(
              tr(status, [updates._errorCode]),
              style: TextStyle(
                color: status == TextId.relinkNoUpdate ? muted : accent,
              ),
            ),
          ],
          if (updates._phase case final phase?) ...[
            const SizedBox(height: 10),
            Text(
              tr(switch (phase) {
                UpdatePhase.preparing => TextId.relinkUpdatePreparing,
                UpdatePhase.downloading => TextId.relinkUpdateDownloading,
                UpdatePhase.installing => TextId.relinkUpdateInstalling,
              }),
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: updates._progress),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: updates._busy ? null : () => updates._check(version),
                child: Text(
                  tr(
                    updates._checking
                        ? TextId.relinkCheckingUpdates
                        : TextId.relinkCheckUpdates,
                  ),
                ),
              ),
              if (updates._release case final release?)
                FilledButton(
                  onPressed: updates._busy
                      ? null
                      : () => updates._install(release),
                  child: Text(
                    tr(
                      release.installer.endsWith('.dmg')
                          ? TextId.macUpdate
                          : TextId.relinkInstallUpdate,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
