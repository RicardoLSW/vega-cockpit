import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:cockpit/remote.dart';
import 'package:cockpit/settings.dart';
import 'package:cockpit/skyline.dart';
import 'package:cockpit/update/native_update.dart' show UpdateJob;
import 'package:cockpit/update/release.dart';
import 'package:cockpit/update/sheet.dart';
import 'package:cockpit/update/windows.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const version = '3.10.0';
const zipName = 'VEGA-$version-Windows-x64.zip';
final payload = utf8.encode('synthetic Windows runtime');
final metadata = <String, dynamic>{
  'tag_name': 'v$version',
  'prerelease': false,
  'draft': false,
  'body': '## 本次更新\n\n- 第一项\n- 第二项\n- 第三项\n\n## 安装\n1. 不作为更新说明',
  'published_at': '2026-12-20T00:00:00Z',
  'assets': [
    for (final name in [zipName, 'SHA256SUMS', 'SHA256SUMS.sig'])
      {'name': name},
  ],
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'only strict newer stable releases qualify; notes stop at installation',
    () {
      final release = Release.parse(metadata);
      expect(release.compare('3.9.99'), isPositive);
      expect(release.compare(version), 0);
      expect(release.compare('4.0.0'), isNegative);
      expect(release.notes, ['第一项', '第二项', '第三项']);
      for (final patch in [
        {'prerelease': true},
        {'draft': true},
        {'tag_name': 'v3.10.0-rc.1'},
        {'tag_name': 'v03.10.0'},
        {'tag_name': 'v3.10.0/other'},
        {'tag_name': 'latest'},
      ]) {
        expect(
          () => Release.parse({...metadata, ...patch}),
          throwsA(isA<UpdateFailure>()),
        );
      }
    },
  );
  test(
    'manifest binds exact asset bytes and version to an independent key',
    () async {
      final signer = Ed25519();
      final keys = await signer.newKeyPair();
      final key = base64Encode((await keys.extractPublicKey()).bytes);
      final sums = utf8.encode('${sha256.convert(payload)}  $zipName\n');
      final signature = (await signer.sign(sums, keyPair: keys)).bytes;
      expect(
        await verifyManifest(sums, signature, zipName, key),
        sha256.convert(payload).toString(),
      );
      for (final (bytes, sig, name, pin) in [
        (sums, signature, zipName, ''),
        (sums, signature, 'VEGA-3.11.0-Windows-x64.zip', key),
        ([...sums, 10], signature, zipName, key),
        (sums, List.filled(64, 0), zipName, key),
        (
          [...sums, ...sums],
          (await signer.sign([...sums, ...sums], keyPair: keys)).bytes,
          zipName,
          key,
        ),
      ]) {
        await expectLater(
          verifyManifest(bytes, sig, name, pin),
          throwsA(isA<UpdateFailure>()),
        );
      }
    },
  );
  test('Latest accepts only the official stable tag, without following it', () async {
    for (final location in [
      '$project/releases/tag/v$version',
      '/RicardoLSW/vega-cockpit/releases/tag/v$version',
      'https://other.invalid/releases/tag/v$version',
      'https://github.com/other/repo/releases/tag/v$version',
      'http://github.com/RicardoLSW/vega-cockpit/releases/tag/v$version',
      'https://user@github.com/RicardoLSW/vega-cockpit/releases/tag/v$version',
      'https://github.com:8443/RicardoLSW/vega-cockpit/releases/tag/v$version',
      '$project/releases/tag/v$version-rc.1',
      '$project/releases/tag/v$version?other',
      '$project/releases/tag/v$version#other',
      '$project/releases/tag/v$version/file',
      '',
    ]) {
      var calls = 0;
      final source = GitHub(
        MockClient((request) async {
          calls++;
          expect(request.url.toString(), '$project/releases/latest');
          expect(request.followRedirects, isFalse);
          expect(request.headers.containsKey('authorization'), isFalse);
          return http.Response('', 302, headers: {'location': location});
        }),
      );
      if (location == '$project/releases/tag/v$version' ||
          location.startsWith('/RicardoLSW/')) {
        expect((await source.latest()).version, version);
      } else {
        await expectLater(
          source.latest(),
          throwsA(isA<UpdateFailure>()),
          reason: location,
        );
      }
      expect(calls, 1);
      source.close();
    }
  });
  test(
    'ordinary 403 is not rate limiting; only explicit limits start cooldown',
    () async {
      final reset = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 120;
      for (final (status, headers, wait) in [
        (403, <String, String>{}, 0),
        (
          403,
          {'x-ratelimit-remaining': '12', 'x-ratelimit-reset': '$reset'},
          0,
        ),
        (403, {'retry-after': 'bad'}, 0),
        (403, {'retry-after': '45'}, 45),
        (
          403,
          {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '$reset'},
          120,
        ),
        (
          429,
          {
            'retry-after': HttpDate.format(
              DateTime.fromMillisecondsSinceEpoch(reset * 1000),
            ),
          },
          120,
        ),
        (429, <String, String>{}, 60),
        (429, {'retry-after': '9999999'}, 86400),
      ]) {
        final source = GitHub(
          MockClient((_) async => http.Response('', status, headers: headers)),
        );
        await expectLater(
          source.latest(),
          throwsA(
            isA<UpdateFailure>()
                .having(
                  (e) => e.title,
                  'title',
                  wait == 0 ? 'GitHub 拒绝访问' : '检查过于频繁',
                )
                .having(
                  (e) => e.wait,
                  'wait',
                  wait == 120 ? inInclusiveRange(115, 120) : equals(wait),
                ),
          ),
        );
        source.close();
      }
    },
  );
  test('403 API message can identify a secondary limit without exhausting the primary quota', () async {
    for (final (body, wait) in [
      (
        '{"message":"You have exceeded a secondary rate limit. Please wait."}',
        60,
      ),
      ('{"message":"API rate limit exceeded for example"}', 60),
      ('{"message":"Resource not accessible"}', 0),
      ('<html>403</html>', 0),
      (
        '{"message":"You have exceeded a secondary rate limit.${'x' * 5000}"}',
        0,
      ),
    ]) {
      final source = GitHub(
        MockClient(
          (_) async => http.Response(
            body,
            403,
            headers: {
              'x-ratelimit-remaining': '20',
              'x-ratelimit-reset':
                  '${DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3000}',
            },
          ),
        ),
      );
      await expectLater(
        source.details(Release.parse(metadata)),
        throwsA(
          isA<UpdateFailure>()
              .having(
                (e) => e.title,
                'title',
                wait > 0 ? '检查过于频繁' : 'GitHub 拒绝访问',
              )
              .having((e) => e.wait, 'wait', wait),
        ),
      );
      source.close();
    }
  });
  test('repeated checks use one request; expiry and network failures force refresh', () async {
    final session = Session();
    addTearDown(session.dispose);
    var calls = 0;
    var now = DateTime.utc(2026);
    final job = UpdateJob.forTest(
      session,
      version,
      Target.android,
      '',
      now: () => now,
    );
    await http.runWithClient(
      () async {
        Future<Release> check(bool update) =>
            job.run(update, (_, {version, received = 0, total}) {});
        expect((await check(false)).version, version);
        expect((await check(true)).version, version);
        expect(calls, 1);
        now = now.add(const Duration(minutes: 1));
        await expectLater(check(false), throwsA(same(offline)));
        await expectLater(check(false), throwsA(same(offline)));
        expect((await check(false)).version, version);
        expect(calls, 4);
      },
      () => MockClient((request) async {
        calls++;
        if (calls == 2) throw http.ClientException('mock offline');
        if (calls == 3) throw TimeoutException('mock timeout');
        expect(request.url.toString(), '$project/releases/latest');
        return http.Response(
          '',
          302,
          headers: {'location': '$project/releases/tag/v$version'},
        );
      }),
    );
  });
  testWidgets('builds without an update key offer only manual upgrades', (
    tester,
  ) async {
    for (final target in [Target.android, Target.installed, Target.portable]) {
      final actions = <bool>[];
      final opened = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateSheet(
              key: UniqueKey(),
              current: '3.0.3',
              target: target,
              hasReleaseKey: false,
              cancel: () {},
              run: (update, _) async {
                actions.add(update);
                return Release.parse({...metadata, 'assets': []});
              },
              openPage: (url) async {
                opened.add(url);
                return false;
              },
            ),
          ),
        ),
      );
      expect(find.text('检查并更新'), findsNothing);
      expect(find.textContaining('手动安装'), findsOneWidget);
      expect(actions, isEmpty);
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.textContaining('SHA256SUMS'), findsOneWidget);
      if (target == Target.android) {
        expect(find.textContaining('Android APK'), findsOneWidget);
      }
      expect(find.text('下载并安装'), findsNothing);
      expect(find.text('更新并重启 VEGA'), findsNothing);
      expect(opened, isEmpty);
      await tester.tap(find.text('前往官方发布页'));
      await tester.pumpAndSettle();
      const page = '$releasesPage/tag/v$version';
      expect(opened, [Uri.parse(page)]);
      expect(find.text(page), findsOneWidget);
      expect(actions, [false]);
    }
  });
  testWidgets(
    'failed refresh clears old success and offers the official release page',
    (tester) async {
      var calls = 0;
      final opened = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateSheet(
              current: version,
              target: Target.android,
              hasReleaseKey: true,
              cancel: () {},
              openPage: (url) async {
                opened.add(url);
                return false;
              },
              run: (_, _) async {
                if (++calls == 1) return Release.parse(metadata);
                if (calls == 2) throw offline;
                return Completer<Release>().future;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('仅检查'));
      await tester.pumpAndSettle();
      expect(find.text('已是最新正式版'), findsOneWidget);
      await tester.tap(find.text('重新检查'));
      await tester.pumpAndSettle();
      expect(find.text(offline.title), findsOneWidget);
      expect(find.text('已是最新正式版'), findsNothing);
      expect(opened, isEmpty);
      await tester.tap(find.text('前往官方发布页'));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('$project/releases')]);
      expect(find.text('$project/releases'), findsOneWidget);
      await tester.tap(find.text('重新检查'));
      await tester.pump();
      await tester.tap(find.text('取消检查'));
      await tester.pumpAndSettle();
      expect(find.text('已是最新正式版'), findsNothing);
    },
  );
  test(
    'failed launch rolls back runtime only and tests the previous version',
    () async {
      final root = Directory.systemTemp.createTempSync();
      addTearDown(() => root.deleteSync(recursive: true));
      final stage = root.createTempSync('.vega-update-');
      final next = Directory('${stage.path}/next')..createSync();
      final original = File('${root.path}/cockpit.exe')
        ..writeAsStringSync('old');
      final personal = File('${root.path}/notes')..writeAsStringSync('keep');
      File('${next.path}/cockpit.exe').writeAsStringSync('new');
      final boots = <String>[];
      final result = await swapRuntime(stage, (rollback) async {
        boots.add(original.readAsStringSync());
        return rollback;
      });
      expect(result, Boot.restored);
      expect(boots, ['new', 'old']);
      expect(personal.readAsStringSync(), 'keep');
      expect(original.readAsStringSync(), 'old');
    },
  );
  test(
    'mismatched details and redirects outside the asset CDN fail closed',
    () async {
      final tag = Release.parse(metadata);
      final mismatch = GitHub(
        MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode({...metadata, 'tag_name': 'v3.9.9'})),
            200,
          ),
        ),
      );
      await expectLater(mismatch.details(tag), throwsA(same(invalid)));
      mismatch.close();
      var calls = 0;
      final source = GitHub(
        MockClient((request) async {
          calls++;
          return http.Response(
            '',
            302,
            headers: {
              'location': request.url.host == 'api.github.com'
                  ? 'https://release-assets.githubusercontent.com/notes'
                  : 'https://other.invalid/$zipName',
            },
          );
        }),
      );
      await expectLater(source.details(tag), throwsA(same(untrusted)));
      await expectLater(
        source.read(source.asset(tag, zipName), sizeLimit).drain<void>(),
        throwsA(same(untrusted)),
      );
      expect(calls, 2);
      source.close();
    },
  );
  test('signed Latest → GitHub CDN → staged helper and runtime; damaged download is refused', () async {
    final archive = Archive();
    for (final path in [
      'cockpit.exe',
      'vega-host.exe',
      'data/app.so',
      'flutter_windows.dll',
      'data/flutter_assets/assets/version.txt',
      'vega-edition.txt',
    ]) {
      archive.addFile(
        ArchiveFile.string(
          path,
          path.endsWith('version.txt') ? version : 'synthetic',
        ),
      );
    }
    final zip = ZipEncoder().encode(archive);
    final signer = Ed25519();
    final pair = await signer.newKeyPair();
    final pin = base64Encode((await pair.extractPublicKey()).bytes);
    final sums = utf8.encode('${sha256.convert(zip)}  $zipName\n');
    final signature = await signer.sign(sums, keyPair: pair);
    final source = GitHub(
      MockClient((request) async {
        expect(request.url.scheme, 'https');
        expect(request.headers.containsKey('authorization'), isFalse);
        if (request.url.toString() == '$project/releases/latest') {
          return http.Response(
            '',
            302,
            headers: {'location': '$project/releases/tag/v$version'},
          );
        }
        if (request.url.host == 'api.github.com') {
          expect(
            request.url.path,
            '/repos/RicardoLSW/vega-cockpit/releases/tags/v$version',
          );
          return http.Response.bytes(utf8.encode(jsonEncode(metadata)), 200);
        }
        if (request.url.host == 'github.com') {
          expect(
            request.url.path,
            startsWith('/RicardoLSW/vega-cockpit/releases/download/v$version/'),
          );
          return http.Response(
            '',
            302,
            headers: {
              'location':
                  'https://release-assets.githubusercontent.com/${request.url.pathSegments.last}',
            },
          );
        }
        final data = switch (request.url.pathSegments.last) {
          'SHA256SUMS' => sums,
          'SHA256SUMS.sig' => signature.bytes,
          zipName => zip,
          _ => throw StateError('unexpected request'),
        };
        return http.Response.bytes(data, 200);
      }),
    );
    final tag = await source.latest();
    await expectLater(
      source.manifest(tag, tag.zip, pin),
      throwsA(same(missing)),
    );
    final latest = await source.details(tag);
    final manifest = await source.manifest(latest, latest.zip, pin);
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final stage = root.createTempSync('.vega-update-');
    File('${stage.path}/SHA256SUMS').writeAsBytesSync(manifest.sums);
    File('${stage.path}/SHA256SUMS.sig').writeAsBytesSync(manifest.signature);
    final file = File('${stage.path}/payload');
    final progress = <int>[];
    await source
        .read(
          source.asset(latest, latest.zip),
          sizeLimit,
          progress: (bytes, total) => progress.add(bytes),
        )
        .pipe(file.openWrite());
    expect(progress.last, zip.length);
    await unpack(stage, version, 'runner', pin: pin);
    expect(File('${stage.path}/runner/vega-edition.txt').existsSync(), false);
    file.writeAsBytesSync([1, 2, 3]);
    await expectLater(
      unpack(stage, version, 'next', pin: pin),
      throwsA(same(untrusted)),
    );
    expect(Directory('${stage.path}/next').existsSync(), false);
    file.writeAsBytesSync(zip);
    await unpack(stage, version, 'next', pin: pin);
    expect(
      await swapRuntime(stage, (rollback) async => !rollback),
      Boot.updated,
    );
    source.close();
    await expectLater(source.latest(), throwsA(same(interrupted)));
  });
  test('only runtime paths are allowed; rollback without acknowledgement needs repair', () async {
    for (final name in [
      '../cockpit.exe',
      'data/../../bad',
      'data/C:file',
      'data/NUL',
      'data/hello.',
      'data/x\\y',
      'notes',
      'unins000.exe',
      '/data/x',
      'cockpit-web',
      'cockpit-web/index.html',
    ]) {
      expect(validEntry(name), isFalse, reason: name);
    }
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final stage = root.createTempSync('.vega-update-');
    Directory('${stage.path}/next').createSync();
    File('${stage.path}/next/cockpit.exe').writeAsStringSync('new');
    expect(await swapRuntime(stage, (_) async => false), Boot.repair);
  });
  test('rate limit, missing release, malformed metadata and oversized payload fail closed', () async {
    for (final (code, expected) in [
      (429, '检查过于频繁'),
      (404, '未找到正式版'),
      (503, offline.title),
      (200, invalid.title),
    ]) {
      final source = GitHub(
        MockClient(
          (_) async =>
              http.Response('bad', code, headers: {'retry-after': '42'}),
        ),
      );
      await expectLater(
        source.latest(),
        throwsA(
          predicate(
            (e) =>
                e is UpdateFailure &&
                e.title == expected &&
                (code != 429 || e.wait == 42),
          ),
        ),
      );
    }
    final source = GitHub(MockClient((_) async => http.Response('long', 200)));
    expect(
      () => source.asset(Release.parse(metadata), 'missing.apk'),
      throwsA(same(missing)),
    );
    await expectLater(
      source.read(Uri.parse(project), 2).drain<void>(),
      throwsA(same(untrusted)),
    );
  });
  test(
    'real update job checks only on request and stops at Android confirmation',
    () async {
      const channel = MethodChannel('vega/update');
      const apk = 'VEGA-$version-Android.apk';
      final directory = await Directory.systemTemp.createTemp();
      final session = Session();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        session.dispose();
        await directory.delete(recursive: true);
      });
      final signer = Ed25519();
      final keys = await signer.newKeyPair();
      final public = base64Encode((await keys.extractPublicKey()).bytes);
      final sums = utf8.encode('${sha256.convert(payload)}  $apk\n');
      final sig = await signer.sign(sums, keyPair: keys);
      final calls = <String>[];
      var payloadBytes = payload;
      final phases = <Phase>[];
      void progress(
        Phase phase, {
        String? version,
        int received = 0,
        int? total,
      }) => phases.add(phase);
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'directory') return directory.path;
        expect(call.method, 'install');
        expect(call.arguments['version'], version);
        expect(File(call.arguments['path']).readAsBytesSync(), payload);
        return false;
      });
      await http.runWithClient(
        () async {
          final job = UpdateJob.forTest(
            session,
            '3.0.0',
            Target.android,
            public,
          );
          expect(calls, isEmpty);
          expect((await job.run(false, progress)).notes, hasLength(3));
          await job.run(false, progress);
          expect(calls, ['latest', 'v$version']);
          expect(phases, isEmpty);
          await expectLater(
            job.run(true, progress),
            throwsA(predicate((e) => e is UpdateFailure && e.title == '已取消安装')),
          );
          expect(calls, [
            'latest',
            'v$version',
            'latest',
            'v$version',
            'SHA256SUMS',
            'SHA256SUMS.sig',
            'directory',
            apk,
            'install',
          ]);
          expect(
            phases,
            containsAllInOrder([
              Phase.downloading,
              Phase.verifying,
              Phase.system,
            ]),
          );
          expect(directory.listSync(), isEmpty);
          payloadBytes = utf8.encode('damaged');
          await expectLater(job.run(true, progress), throwsA(same(untrusted)));
          expect(calls.where((s) => s == 'install').length, 1);
          expect(directory.listSync(), isEmpty);
          final unpinned = UpdateJob.forTest(
            session,
            '3.0.0',
            Target.android,
            '',
          );
          await expectLater(
            unpinned.run(true, progress),
            throwsA(isA<UpdateFailure>()),
          );
          expect(calls.last, 'latest');
          final current = UpdateJob.forTest(
            session,
            version,
            Target.android,
            public,
          );
          await current.run(true, progress);
          expect(calls.last, 'latest');
        },
        () => MockClient((request) async {
          final name = request.url.pathSegments.last;
          calls.add(name);
          if (name == 'latest') {
            return http.Response(
              '',
              302,
              headers: {'location': '$project/releases/tag/v$version'},
            );
          }
          return http.Response.bytes(switch (name) {
            'v$version' => utf8.encode(
              jsonEncode({
                ...metadata,
                'assets': [
                  ...metadata['assets'],
                  {'name': apk},
                ],
              }),
            ),
            'SHA256SUMS' => sums,
            'SHA256SUMS.sig' => sig.bytes,
            apk => payloadBytes,
            _ => throw StateError('unexpected request'),
          }, 200);
        }),
      );
    },
  );
  testWidgets('both settings headings expose the update sheet', (tester) async {
    final session = Session();
    for (final active in [false, true]) {
      session.active = active;
      await tester.pumpWidget(
        MaterialApp(
          home: Settings(session: session, close: () {}),
        ),
      );
      expect(find.text('版本与更新'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
  for (final size in [const Size(320, 640), const Size(1440, 900)]) {
    testWidgets(
      'offline on entry; check only, expand, then authorize once at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final actions = <bool>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: cockpitTheme(),
            home: Scaffold(
              body: UpdateSheet(
                current: '3.0.0',
                target: Target.portable,
                hasReleaseKey: true,
                run: (update, progress) async {
                  actions.add(update);
                  return Release.parse(metadata);
                },
                cancel: () {},
              ),
            ),
          ),
        );
        expect(actions, isEmpty);
        await tester.tap(find.text('仅检查'));
        await tester.pumpAndSettle();
        expect(actions, [false]);
        expect(find.text('发现新版本'), findsOneWidget);
        await tester.tap(find.text('全部 3 条'));
        await tester.pumpAndSettle();
        expect(find.textContaining('第三项'), findsOneWidget);
        await tester.tap(find.text('更新并重启 VEGA'));
        await tester.pumpAndSettle();
        expect(actions, [false, true]);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'render R4.1 with bundled fonts and verify accessible phase controls',
    (tester) async {
      await tester.runAsync(() async {
        for (final (name, path) in [
          ('VegaMono', 'assets/Inconsolata.ttf'),
          ('VegaMonoCJK', 'assets/NotoSansMonoCJKsc-Bold.otf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(name)..addFont(rootBundle.load(path))).load();
        }
      });
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      for (final size in [
        const Size(390, 844),
        const Size(1440, 900),
        const Size(320, 640),
        const Size(1024, 768),
      ]) {
        tester.view.physicalSize = size;
        for (final phase in [
          null,
          Phase.downloading,
          Phase.success,
          Phase.repair,
          Phase.restored,
          Phase.installing,
          Phase.restarting,
        ]) {
          final pending = Completer<Release>();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: cockpitTheme(),
                home: Scaffold(
                  body: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      disableAnimations: true,
                      textScaler: TextScaler.linear(
                        size.width == 320 ? 1.5 : 1,
                      ),
                    ),
                    child: UpdateSheet(
                      key: UniqueKey(),
                      current: phase == Phase.success ? version : '3.0.0',
                      target: Target.installed,
                      hasReleaseKey: true,
                      initial: phase == Phase.downloading ? null : phase,
                      cancel: () {},
                      run: (update, progress) async {
                        if (phase == Phase.downloading) {
                          progress(
                            Phase.downloading,
                            version: version,
                            received: 65000000,
                            total: 100000000,
                          );
                          return pending.future;
                        }
                        return Release.parse({
                          ...metadata,
                          'body': '- 副屏恢复连接后，保留上次固定的工作站。\n- 临近目的地时，放大量子航行倒计时。\n- 合成演示',
                        });
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          if (phase == null || phase == Phase.downloading) {
            await tester.tap(find.text(phase == null ? '仅检查' : '检查并更新'));
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          if (phase == Phase.downloading) {
            expect(find.text('取消更新'), findsOneWidget);
            expect(find.textContaining('65%'), findsOneWidget);
          }
          if (phase == Phase.installing || phase == Phase.restarting) {
            expect(find.byType(TextButton), findsNothing);
            expect(find.byTooltip('返回'), findsNothing);
          }
          expect(tester.takeException(), isNull);
          if ([null, Phase.downloading, Phase.success].contains(phase)) {
            final layer =
                boundary.currentContext!.findRenderObject()
                    as RenderRepaintBoundary;
            await tester.runAsync(() async {
              final image = await layer.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              image.dispose();
              final folder = await Directory('build/update-screens')
                  .create(recursive: true);
              await File(
                '${folder.path}/${size.width.toInt()}-${phase?.name ?? 'found'}.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
            });
          }
          if (phase == Phase.downloading) {
            await tester.tap(find.text('取消更新'));
            pending.complete(Release.parse(metadata));
            await tester.pump();
          }
        }
      }
    },
  );
  test('standalone targets exclude Web and removed sharing', () {
    expect(Target.values.map((t) => t.name), [
      'installed',
      'portable',
      'unknown',
      'android',
      'ios',
    ]);
    expect(File('lib/update/web_update.dart').existsSync(), isFalse);
    final source = File('lib/update/sheet.dart').readAsStringSync();
    expect(source, isNot(contains('web_update')));
  });
  testWidgets(
    'missing notes, write denial and retry cooldown never imply success',
    (tester) async {
      var calls = 0;
      Future<Release> run(bool update, Progress progress) async {
        calls++;
        if (calls == 1) throw noAccess;
        if (calls == 2) throw const UpdateFailure('检查过于频繁', '稍后重试', wait: 2);
        return Release.parse({...metadata, 'body': null});
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateSheet(
              key: UniqueKey(),
              current: '3.0.0',
              target: Target.installed,
              hasReleaseKey: true,
              run: run,
              cancel: () {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('检查并更新'));
      await tester.pumpAndSettle();
      expect(find.text(noAccess.title), findsOneWidget);
      expect(find.text('已是最新正式版'), findsNothing);
      await tester.tap(find.text('重新检查'));
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('重新检查'));
      await tester.pumpAndSettle();
      expect(find.text('此版本未提供更新说明。'), findsOneWidget);
      expect(calls, 3);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('update copy has no Web, sharing or read-only after restore', (
    tester,
  ) async {
    const removed = ['Web', '网页', '浏览器', '/v3/', '共享', '副屏', '只读'];
    for (final target in Target.values) {
      for (final phase in [
        null,
        Phase.checking,
        Phase.downloading,
        Phase.verifying,
        Phase.installing,
        Phase.restarting,
        Phase.system,
        Phase.success,
        Phase.restored,
        Phase.repair,
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: UpdateSheet(
                key: UniqueKey(),
                current: '3.0.0',
                target: target,
                initial: phase,
                run: (update, progress) async => Release.parse(metadata),
                cancel: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        for (final text
            in tester
                .widgetList<Text>(find.byType(Text))
                .map((widget) => widget.data ?? '')) {
          for (final word in removed) {
            expect(
              text,
              isNot(contains(word)),
              reason: '$target $phase: $text',
            );
          }
        }
      }
    }
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'Windows and Android success copy describes standalone reconnect',
    (tester) async {
      for (final target in [
        Target.installed,
        Target.portable,
        Target.android,
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: UpdateSheet(
                key: UniqueKey(),
                current: version,
                target: target,
                initial: Phase.success,
                run: (update, progress) async => Release.parse(metadata),
                cancel: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        final copy = tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data ?? '')
            .join('\n');
        expect(copy, isNot(contains('手动开启共享')));
        expect(copy, isNot(contains('副屏')));
        if (target == Target.android) {
          expect(copy, isNot(contains('Windows 主机')));
        }
      }
    },
  );
  testWidgets('cancel discards late responses and duplicates', (tester) async {
    final result = Completer<Release>();
    var count = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdateSheet(
            current: '3.0.0',
            target: Target.installed,
            hasReleaseKey: true,
            run: (update, progress) {
              count++;
              return result.future;
            },
            cancel: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('检查并更新'));
    await tester.tap(find.text('检查并更新'));
    await tester.pump();
    await tester.tap(find.text('取消检查'));
    result.complete(Release.parse(metadata));
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text('检查并更新'), findsOneWidget);
    expect(find.text('发现新版本'), findsNothing);
  });
}
