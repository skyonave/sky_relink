import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sky_relink/src/localization/relink_strings.dart';
import 'package:sky_relink/src/updates/github_releases.dart';
import 'package:sky_relink/src/updates/install_update.dart';
import 'package:sky_relink/src/updates/update_settings.dart';

const _digest =
    'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789';
const _installer = 'SkyRelink-Setup-0.10.0-x64.msi';
const _update = RelinkRelease('v0.10.0', _installer, 50000, _digest);

Map<String, Object?> _release({
  String tag = 'v0.10.0',
  String asset = _installer,
  String state = 'uploaded',
  String digest = 'sha256:$_digest',
  bool draft = false,
  bool prerelease = false,
}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': prerelease,
  'assets': [
    {
      'name': asset,
      'state': state,
      'size': 50000,
      'digest': digest,
      'browser_download_url': 'https://example.com/setup.msi',
    },
  ],
};

Widget _settings(RelinkUpdates updates) => MaterialApp(
  home: Scaffold(
    body: UpdateSettings(version: '0.3.0', updates: updates),
  ),
);

void main() {
  test('macOS selects the matching stable universal DMG only', () {
    const name = 'SkyRelink-0.10.0-macos-universal.dmg';
    expect(
      findRelinkUpdate('0.9.1', _release(asset: name), mac: true)?.installer,
      name,
    );
    expect(findRelinkUpdate('0.9.1', _release(asset: name)), isNull);
    expect(findRelinkUpdate('0.9.1', _release(), mac: true), isNull);
    expect(
      findRelinkUpdate(
        '0.9.1',
        _release(asset: 'SkyRelink-0.10.0-macos-universal-test.dmg'),
        mac: true,
      ),
      isNull,
    );
  });
  test('compares numbers and ignores Flutter build metadata', () {
    final update = findRelinkUpdate('0.9.1+27', _release());
    expect(update?.tag, 'v0.10.0');
    expect(update?.size, 50000);
    expect(update?.digest, _digest);
    expect(
      update?.download.toString(),
      'https://github.com/skyonave/sky_relink/releases/download/v0.10.0/$_installer',
    );
    expect(findRelinkUpdate('0.10.0+1', _release()), isNull);
    expect(findRelinkUpdate('0.10.1+1', _release()), isNull);
    expect(findRelinkUpdate('1.0.0+1', _release()), isNull);
    expect(findRelinkUpdate('0.10.0-rc.1+1', _release()), isNotNull);
  });

  test('offers only a published MSI with a valid GitHub digest', () {
    const installed = '0.3.0';
    expect(findRelinkUpdate(installed, _release(draft: true)), isNull);
    expect(findRelinkUpdate(installed, _release(prerelease: true)), isNull);
    expect(findRelinkUpdate(installed, _release(state: 'starter')), isNull);
    expect(findRelinkUpdate(installed, _release(digest: '')), isNull);
    expect(
      findRelinkUpdate(
        installed,
        _release(asset: 'SkyRelink-Setup-0.10.0-build50-x64.msi'),
      )?.installer,
      'SkyRelink-Setup-0.10.0-build50-x64.msi',
    );
    for (final name in [
      'SkyRelink-Setup-0.10.0-build50-x64.msi.sha256',
      'SkyRelink-Setup-0.10.0-build50-arm64.msi',
      'SkyRelink-Setup-0.10.0-build50-x64.exe',
      'SkyRelink-Setup-0.9.0-build50-x64.msi',
    ]) {
      expect(findRelinkUpdate(installed, _release(asset: name)), isNull);
    }
    expect(
      () => findRelinkUpdate(installed, _release(tag: '../malformed')),
      throwsFormatException,
    );
  });

  testWidgets('Update starts installation once and shows download progress', (
    tester,
  ) async {
    activeLanguage = RelinkLanguage.english;
    addTearDown(() => activeLanguage = RelinkLanguage.russian);
    final finish = Completer<void>();
    var checks = 0, installs = 0;
    final updates = RelinkUpdates(
      checkRelease: (version) async {
        expect(version, '0.3.0');
        checks++;
        return _update;
      },
      installRelease: (release, progress) {
        expect(release, same(_update));
        installs++;
        progress(UpdatePhase.downloading, 0.5);
        return finish.future;
      },
    );
    addTearDown(updates.dispose);
    await tester.pumpWidget(_settings(updates));
    expect(checks, 0);
    expect(installs, 0);
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text('Version v0.10.0 is available'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pump();
    expect(installs, 1);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_settings(updates));
    expect(find.text('Downloading from GitHub…'), findsOneWidget);
    finish.completeError(const UpdateInstallException(1603));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not install the update (code 1603).'),
      findsOneWidget,
    );
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets('a failed check can be retried', (tester) async {
    var attempts = 0;
    final updates = RelinkUpdates(
      checkRelease: (_) async {
        if (attempts++ == 0) throw TimeoutException('GitHub');
        return null;
      },
    );
    addTearDown(updates.dispose);
    await tester.pumpWidget(_settings(updates));
    await tester.tap(find.text('Проверить обновления'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Не удалось проверить обновления на GitHub. Попробуйте ещё раз.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Проверить обновления'));
    await tester.pumpAndSettle();
    expect(find.text('Обновлений нет.'), findsOneWidget);
  });
}
