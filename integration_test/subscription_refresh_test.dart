import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sky_relink/src/platform/windows/windows_profile_store.dart';
import 'package:sky_relink/src/profiles/profile.dart';

import '../test/subscription_refresh_test.dart' as scenarios;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  scenarios.main();
  testWidgets(
    'Windows encrypted store retains subscription URL across restart',
    (tester) async {
      final directory = await Directory.systemTemp.createTemp(
        'relink-refresh-fixture-',
      );
      try {
        final store = WindowsProfileStore(directory.path);
        final id = await store.installationId();
        final profile = scenarios.profile('first');
        await store.save((profiles: [profile], selectedId: profile.id));
        final reopened = WindowsProfileStore(directory.path);
        final saved = await reopened.load();
        expect(saved!.profiles.single.subscriptionUrl, scenarios.url);
        expect(await reopened.installationId(), id);
        final bytes = await File('${directory.path}/SkyRelink/profiles.bin')
            .readAsBytes();
        expect(String.fromCharCodes(bytes), isNot(contains(scenarios.url)));
        // Older records without a URL still load and request the link once.
        await store.save((
          profiles: [
            const Profile(
              'old',
              'Old',
              'VLESS',
              'example.test:443',
              subscription: (id: 'legacy', host: 'example.test'),
            ),
          ],
          selectedId: 'old',
        ));
        expect(
          (await reopened.load())!.profiles.single.subscriptionUrl,
          isNull,
        );
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );
}
