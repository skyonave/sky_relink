import 'dart:convert';

import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:sky_relink/src/app/relink_app.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sky_relink/main.dart' as client;
import 'package:sky_relink/src/localization/relink_strings.dart';
import 'package:sky_relink/src/profiles/profile.dart';
import 'package:sky_relink/src/profiles/protected_profile_store.dart';

// A QR image encoding the synthetic VLESS profile used below.
const qrImage =
    'iVBORw0KGgoAAAANSUhEUgAAAQ4AAAEOAQAAAABQysQIAAACZ0lEQVR4nO1abarbMBAceQ3vpww9QI'
    '4i36BHevRIvYFylNxA/hmQ2TK7zgfltUlLab0lSzC2LMKORzO7cpIUD2IdHs0AXlM+juEH43fxmvLf'
    'PJfEmNcJWNKI44gjlhkLR8cdpvsoVFVUtRXkilxFFSiiVVrxW31P6Q5PTlnIRV9mbTwiV7+X0vz3c/'
    'mDU8Zc1wnp8EVO83kq/fe+5d9PGa9nunw+Zshp6p++ymmuu0x3+BUdSSvaABSgaHAdrSmliRcjijRI'
    'w7i8A8eU0h7TfRR6F84LyNEtekBEAHmhaTf0rKq0ceTacw2KSFrpWQ0L4YhW9RG7GxGRui0o7c38oS'
    'hBobPUhkQkJh9tG7qet5HAq05rNylZVSVfbIdcWTER6UVHIDs2aCPOWkREyN6d0haIC96pQhuCcgS2'
    '3Oy6rby6jtDNwKNyBIqIGwqUbgrqPPIyKEdq/RuTt/WGXMPrCM4RzPQKP5knMXU02LGcD5omuveb1t'
    'EASkM61H2m+8yqA5wgmIEXt3EJyRG8wlprSizXeqTsGeL23sV5ceGI+fnV0mMiwq2wsl8tduRgVESZ'
    'vu2grKMrG19h3VvaZgiUj20i9G7HFBKRsll1UvzNSecru2IGGBNRY7djrQK8WVUruIE5ahtBnToyN7'
    'DXqnHrkcdWj2w/LlfWYiICg+z4Nlyttnq1ldjOULyk4lJq43Ikvsy4IcJ3OtLIiGDOdtERbMlF7IKG'
    '2+mSxiWt6X09UFnng56nPaf70ymZr099N6GNP8D0rG+n5EV2f+k+63Xia+yio24FN+CqS69/aOyeo+'
    'E15cPY03P5BuI2gqxaNXCmAAAAAElFTkSuQmCC';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('mobile navigation and encrypted profile round trip', (
    tester,
  ) async {
    await client.main([]);
    await tester.pumpAndSettle();
    expect(
      find.text(
        tr(
          Platform.isAndroid ? TextId.connect : TextId.mobileTunnelUnavailable,
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
    expect(
      find.text(
        tr(
          Platform.isAndroid ? TextId.connect : TextId.mobileTunnelUnavailable,
        ),
      ),
      findsNothing,
    );
    const channel = MethodChannel('dev.skyonet.sky_relink/profile_storage');
    final root = await channel.invokeMethod<String>('directory');
    final dir = await Directory(root!).createTemp('storage-test');
    try {
      final store = ProtectedProfileStore(dir);
      const profile = Profile(
        'test',
        'Test',
        'Test',
        '127.0.0.1:1234',
        credentials: {'secret': 'storage-regression-sentinel'},
      );
      final id = await store.installationId();
      await store.save((profiles: [profile], selectedId: profile.id));
      final reopened = ProtectedProfileStore(dir);
      expect(await reopened.installationId(), id);
      final snapshot = await reopened.load();
      expect(snapshot?.selectedId, profile.id);
      expect(snapshot?.profiles.single.credentials, profile.credentials);
      final bytes = await File.fromUri(dir.uri.resolve('profiles.bin'))
          .readAsBytes();
      expect(
        String.fromCharCodes(bytes),
        isNot(contains('storage-regression-sentinel')),
      );
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: !(Platform.isAndroid || Platform.isIOS));
  testWidgets('scan, confirm and reopen an encrypted QR profile', (
    tester,
  ) async {
    const channel = MethodChannel('dev.skyonet.sky_relink/profile_storage');
    final root = await channel.invokeMethod<String>('directory');
    final dir = await Directory(root!).createTemp('qr-test');
    try {
      final store = ProtectedProfileStore(dir);
      await tester.pumpWidget(RelinkApp(profileStore: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr(TextId.addProfile)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr(TextId.scanQr)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
      final file = await File.fromUri(dir.uri.resolve('qr.png'))
          .writeAsBytes(base64Decode(qrImage));
      final capture = await scanner.controller!.analyzeImage(
        file.path,
        formats: [BarcodeFormat.qrCode],
      );
      expect(capture?.barcodes.single.rawValue, endsWith('#QR-Fixture'));
      scanner.onDetect!(capture!);
      await tester.pumpAndSettle();
      expect(await store.load(), isNull);
      await tester.tap(
        find.widgetWithText(FilledButton, tr(TextId.importAction)),
      );
      await tester.pumpAndSettle();
      expect(find.text('QR-Fixture'), findsOneWidget);
      final reopened = ProtectedProfileStore(dir);
      for (
        var attempt = 0;
        attempt < 25 && await reopened.load() == null;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        (await reopened.load())?.profiles.single.endpoint,
        'example.test:8443',
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await dir.delete(recursive: true);
    }
  }, skip: !Platform.isAndroid);
}
