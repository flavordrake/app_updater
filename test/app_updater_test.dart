import 'dart:convert';
import 'dart:io';

import 'package:app_updater/app_updater.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The shared self-update path (extracted from opsurface lib/update).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<int> apk = utf8.encode('fake apk bytes');
  final String digest = sha256.convert(apk).toString();
  Map<String, Object?> manifest({int code = 7, String? sha}) => <String, Object?>{
        'version': '0.1.0+$code',
        'versionCode': code,
        'url': 'https://h.ts.net/app/app-0.1.0+$code-20260927T000000+0000.apk',
        'sha256': sha ?? digest,
        'builtAt': '2026-09-27T00:00:00Z',
        'notes': '',
      };

  group('manifest', () {
    test('parses the published shape and refuses what cannot be verified', () {
      expect(UpdateInfo.fromJson(manifest()).versionCode, 7);
      expect(() => UpdateInfo.fromJson(<String, dynamic>{...manifest(), 'sha256': 'abc'}), throwsA(isA<UpdateException>()));
      expect(() => UpdateInfo.fromJson(<String, dynamic>{...manifest(), 'versionCode': '7'}), throwsA(isA<UpdateException>()));
      expect(() => UpdateInfo.fromJson(<String, dynamic>{...manifest(), 'url': 'not a url'}), throwsA(isA<UpdateException>()));
    });

    test('the running ordinal is the compiled-in define, else the platform number, else 0', () {
      expect(runningOrdinal(define: '5', platformBuildNumber: '2005'), 5);
      expect(runningOrdinal(define: '', platformBuildNumber: '3'), 3);
      expect(runningOrdinal(define: '', platformBuildNumber: 'x'), 0);
      expect(latestManifestUrl(Uri.parse('https://h/app//')).toString(), 'https://h/app/latest.json');
    });
  });

  group('checker', () {
    test('offers a newer build, stays quiet when current, and tries every URL before failing', () async {
      final List<Uri> hit = <Uri>[];
      final UpdateChecker c = UpdateChecker(httpClient: MockClient((http.Request r) async {
        hit.add(r.url);
        if (r.url.host == 'down') return http.Response('', 502);
        return http.Response(jsonEncode(manifest()), 200);
      }));
      expect((await c.check(<Uri>[Uri.parse('https://down/latest.json'), Uri.parse('https://up/latest.json')], running: 6))?.versionCode, 7);
      expect(await c.check(<Uri>[Uri.parse('https://up/latest.json')], running: 7), isNull);
      await expectLater(c.check(<Uri>[Uri.parse('https://down/latest.json')], running: 1), throwsA(isA<UpdateException>().having((UpdateException e) => e.message, 'message', contains('https://down/latest.json'))));
      expect(hit.first.host, 'down');
    });
  });

  group('installer', () {
    late Directory cache;
    final List<MethodCall> calls = <MethodCall>[];
    setUp(() {
      cache = Directory.systemTemp.createTempSync('app_updater_');
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(UpdateInstaller.channel, (MethodCall call) async {
        calls.add(call);
        return switch (call.method) { 'cacheDir' => cache.path, 'installApk' => true, _ => null };
      });
    });

    test('a verified APK is written under cache/app_updater and handed off', () async {
      final UpdateInstaller i = UpdateInstaller(httpClient: MockClient((http.Request r) async => http.Response.bytes(apk, 200)));
      final List<UpdateProgress> seen = await i.install(UpdateInfo.fromJson(manifest())).toList();
      expect(seen.last.stage, UpdateStage.handedOff);
      final String path = calls.firstWhere((MethodCall c) => c.method == 'installApk').arguments['path'] as String;
      expect(path, startsWith('${cache.path}/app_updater/'));
      expect(File(path).readAsBytesSync(), apk);
      expect(calls.map((MethodCall c) => c.method), <String>['cacheDir', 'verifyApk', 'installApk']);
      expect(calls[1].arguments['path'], path);
    });

    test('a digest mismatch fails and nothing is written or handed off', () async {
      final UpdateInstaller i = UpdateInstaller(httpClient: MockClient((http.Request r) async => http.Response.bytes(utf8.encode('tampered'), 200)));
      final List<UpdateProgress> seen = await i.install(UpdateInfo.fromJson(manifest())).toList();
      expect(seen.last.stage, UpdateStage.failed);
      expect(seen.last.message, contains('checksum mismatch'));
      expect(calls.where((MethodCall c) => c.method == 'installApk' || c.method == 'verifyApk'), isEmpty);
      expect(Directory('${cache.path}/app_updater').existsSync(), isFalse);
    });

    test('a refused hand-off deletes the APK and says what to grant', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(UpdateInstaller.channel, (MethodCall call) async => switch (call.method) { 'cacheDir' => cache.path, 'verifyApk' => null, _ => false });
      final UpdateInstaller i = UpdateInstaller(httpClient: MockClient((http.Request r) async => http.Response.bytes(apk, 200)), appLabel: 'mobiharness');
      final List<UpdateProgress> seen = await i.install(UpdateInfo.fromJson(manifest())).toList();
      expect(seen.last.message, contains('allow mobiharness to install unknown apps'));
      expect(Directory('${cache.path}/app_updater').listSync(), isEmpty);
    });

    group('signer check', () {
      Future<List<UpdateProgress>> installWith(Future<Object?> Function() verify) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(UpdateInstaller.channel, (MethodCall call) async {
          calls.add(call);
          return switch (call.method) { 'cacheDir' => cache.path, 'verifyApk' => verify(), 'installApk' => true, _ => null };
        });
        return UpdateInstaller(httpClient: MockClient((http.Request r) async => http.Response.bytes(apk, 200))).install(UpdateInfo.fromJson(manifest())).toList();
      }

      void expectRefused(List<UpdateProgress> seen, ApkRejection reason) {
        expect(seen.last.stage, UpdateStage.failed);
        expect(seen.last.error, isA<ApkVerificationException>().having((ApkVerificationException e) => e.reason, 'reason', reason));
        expect(seen.last.message, contains(reason.name));
        expect(calls.where((MethodCall c) => c.method == 'installApk'), isEmpty);
        expect(Directory('${cache.path}/app_updater').listSync(), isEmpty, reason: 'a refused APK is deleted');
      }

      for (final ApkRejection reason in ApkRejection.values) {
        test('a native ${reason.name} refusal fails typed, deletes the APK and never hands off', () async {
          final List<UpdateProgress> seen = await installWith(() async => <String, String>{'reason': reason.name, 'detail': 'why'});
          expectRefused(seen, reason);
          expect((seen.last.error! as ApkVerificationException).detail, 'why');
        });
      }

      test('an unknown native reason fails closed as error', () async {
        expectRefused(await installWith(() async => <String, String>{'reason': 'somethingNew'}), ApkRejection.error);
      });

      test('a platform exception during verification fails closed', () async {
        expectRefused(await installWith(() async => throw PlatformException(code: 'boom')), ApkRejection.error);
      });

      test('a host without the verifyApk handler fails closed', () async {
        expectRefused(await installWith(() async => throw MissingPluginException()), ApkRejection.error);
      });

      test('verify is public for callers that install a prefetched APK themselves', () async {
        final File f = File('${cache.path}/app_updater/prefetched.apk')..createSync(recursive: true);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(UpdateInstaller.channel, (MethodCall call) async => <String, String>{'reason': 'notNewer'});
        final ApkVerificationException? refused = await UpdateInstaller.verify(f);
        expect(refused?.reason, ApkRejection.notNewer);
        expect(f.existsSync(), isFalse);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(UpdateInstaller.channel, (MethodCall call) async => null);
        final File g = File('${cache.path}/app_updater/ok.apk')..createSync(recursive: true);
        expect(await UpdateInstaller.verify(g), isNull);
        expect(g.existsSync(), isTrue);
      });

      test('a native installApk refusal of an unverified file fails the install', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(UpdateInstaller.channel, (MethodCall call) async {
          calls.add(call);
          return switch (call.method) { 'cacheDir' => cache.path, 'verifyApk' => null, _ => throw PlatformException(code: 'unverified', message: 'has not passed verifyApk') };
        });
        final List<UpdateProgress> seen = await UpdateInstaller(httpClient: MockClient((http.Request r) async => http.Response.bytes(apk, 200))).install(UpdateInfo.fromJson(manifest())).toList();
        expect(seen.last.stage, UpdateStage.failed);
        expect(seen.last.message, contains('has not passed verifyApk'));
      });

      test('a malformed native answer fails closed', () async {
        expectRefused(await installWith(() async => true), ApkRejection.error);
      });
    });
  });
}
