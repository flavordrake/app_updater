// Copied into the throwaway host app by tool/device-verify-test.sh and run on
// a device with `flutter test`. Not part of the package (analysis excludes it).
import 'dart:io';

import 'package:app_updater/app_updater.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Fixture asset name to the expected verdict (null: accepted).
const Map<String, ApkRejection?> expected = <String, ApkRejection?>{
  'newer.apk': null,
  'rotated.apk': null,
  'older.apk': ApkRejection.notNewer,
  'same.apk': ApkRejection.notNewer,
  'otherkey.apk': ApkRejection.signerMismatch,
  'otherpkg.apk': ApkRejection.packageMismatch,
  'garbage.apk': ApkRejection.unreadable,
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUpAll(() async {
    final String? cache = await UpdateInstaller.channel.invokeMethod<String>('cacheDir');
    dir = Directory('$cache/app_updater')..createSync(recursive: true);
  });

  Future<File> place(String asset, String as) async {
    final ByteData data = await rootBundle.load('assets/fixtures/$asset');
    return File('${dir.path}/$as')..writeAsBytesSync(data.buffer.asUint8List(), flush: true);
  }

  for (final MapEntry<String, ApkRejection?> e in expected.entries) {
    testWidgets('verify ${e.key}', (WidgetTester _) async {
      final File f = await place(e.key, e.key);
      final ApkVerificationException? refused = await UpdateInstaller.verify(f);
      // ignore: avoid_print
      print('DEVICE-VERIFY ${e.key} -> ${refused == null ? 'accepted' : '${refused.reason.name} (${refused.detail})'}');
      expect(refused?.reason, e.value);
      expect(f.existsSync(), e.value == null, reason: 'refused APKs are deleted, accepted ones kept');
    });
  }

  testWidgets('installApk refuses a file that never passed verifyApk', (WidgetTester _) async {
    final File f = await place('newer.apk', 'unverified.apk');
    await expectLater(UpdateInstaller.channel.invokeMethod<bool>('installApk', <String, Object?>{'path': f.path}), throwsA(isA<PlatformException>().having((PlatformException p) => p.code, 'code', 'unverified')));
    expect(f.existsSync(), isFalse);
  });

  testWidgets('installApk refuses a verified file whose bytes changed after verification', (WidgetTester _) async {
    final File f = await place('newer.apk', 'swapped.apk');
    expect(await UpdateInstaller.verify(f), isNull);
    final File other = await place('otherkey.apk', 'swap-source.apk');
    f.writeAsBytesSync(other.readAsBytesSync(), flush: true);
    await expectLater(UpdateInstaller.channel.invokeMethod<bool>('installApk', <String, Object?>{'path': f.path}), throwsA(isA<PlatformException>().having((PlatformException p) => p.code, 'code', 'unverified')));
  });

  testWidgets('installApk accepts a verified file (true, or false when unknown-apps is not granted)', (WidgetTester _) async {
    final File f = await place('newer.apk', 'handoff.apk');
    expect(await UpdateInstaller.verify(f), isNull);
    final bool? launched = await UpdateInstaller.channel.invokeMethod<bool>('installApk', <String, Object?>{'path': f.path});
    // ignore: avoid_print
    print('DEVICE-VERIFY handoff -> $launched');
    expect(launched, isNotNull);
  });
}
