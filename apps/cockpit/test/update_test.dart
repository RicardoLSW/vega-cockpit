import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cockpit/remote.dart';
import 'package:cockpit/settings.dart';
import 'package:cockpit/skyline.dart';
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
  test(
    'no metadata-supplied URL or cross-origin redirect is followed',
    () async {
      var calls = 0;
      final source = GitHub(
        MockClient((request) async {
          calls++;
          expect(request.url.host, 'api.github.com');
          expect(request.headers.containsKey('authorization'), isFalse);
          return http.Response(
            '',
            302,
            headers: {'location': 'https://other.invalid/update'},
          );
        }),
      );
      await expectLater(source.latest(), throwsA(isA<UpdateFailure>()));
      expect(calls, 1);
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
  testWidgets('cancel discards late responses and duplicates', (tester) async {
    final result = Completer<Release>();
    var count = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdateSheet(
            current: '3.0.0',
            target: Target.installed,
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
