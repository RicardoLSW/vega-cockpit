import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:cockpit/main.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/remote.dart';
import 'package:cockpit/update/native_update.dart';
import 'package:cockpit/update/release.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Session {
  Completer<void>? gate;
  @override
  Future<void> startup([LocalHost? pipe]) async {
    await gate?.future;
  }
}

class _ReadyJob extends UpdateJob {
  _ReadyJob(Session session, Target platform)
    : super.forTest(session, '3.1.0', platform, 'test');
  int starts = 0, installs = 0;
  @override
  final Release ready = Release.parse({
    'tag_name': 'v3.2.0',
    'draft': false,
    'prerelease': false,
  });
  @override
  Future<void> onStartup() async {
    starts++;
  }

  @override
  Future<Release> run(bool update, Progress progress) async {
    if (update) installs++;
    return ready;
  }
}

class _Feed {
  final windows = utf8.encode('test Windows ZIP');
  final android = utf8.encode('test Android APK');
  final requests = <String>[];
  late String pin;
  final files = <String, List<int>>{};
  String latest = '3.2.0';
  Future<void> prepare() async {
    final signer = Ed25519();
    final pair = await signer.newKeyPair();
    pin = base64Encode((await pair.extractPublicKey()).bytes);
    files.addAll({
      'VEGA-3.2.0-Windows-x64-Setup.exe': [1],
      'VEGA-3.2.0-Windows-x64.zip': windows,
      'VEGA-3.2.0-StreamDeck-MK2.zip': [2],
      'VEGA-3.2.0-Android.apk': android,
    });
    final sums = utf8.encode(
      files.entries.map((e) => '${sha256.convert(e.value)}  ${e.key}\n').join(),
    );
    files['SHA256SUMS'] = sums;
    files['SHA256SUMS.sig'] = (await signer.sign(sums, keyPair: pair)).bytes;
  }

  http.Client client() => MockClient((request) async {
    final name = request.url.pathSegments.last;
    requests.add(name);
    if (name == 'latest') {
      return http.Response(
        '',
        302,
        headers: {'location': '$releasesPage/tag/v$latest'},
      );
    }
    if (name == 'v$latest') {
      return http.Response(
        jsonEncode({
          'tag_name': name,
          'draft': false,
          'prerelease': false,
          'assets': [
            for (final asset in files.keys) {'name': asset},
          ],
        }),
        200,
      );
    }
    return http.Response.bytes(files[name]!, 200);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Session session;
  late _Feed feed;
  const channel = MethodChannel('vega/update');
  final native = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('vega-startup-test-');
    session = _Session();
    feed = _Feed();
    await feed.prepare();
    native.clear();
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (call) async {
      native.add(call.method);
      if (call.method == 'directory') return root.path;
      expect(call.method, 'install');
      expect(File(call.arguments['path']).readAsBytesSync(), feed.android);
      return false;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
  UpdateJob job(Target platform, {Stream<bool>? network, String? pin}) =>
      UpdateJob.forTest(
        session,
        '3.1.0',
        platform,
        pin ?? feed.pin,
        windowsRoot: root,
        unmetered: network ?? Stream.value(true),
      );
  void progress(Phase phase, {String? version, int received = 0, int? total}) {}

  testWidgets(
    'opening updates during boot neither loses opt-out nor skips startup',
    (tester) async {
      final updater = _ReadyJob(session, Target.android);
      session.gate = Completer<void>();
      SharedPreferences.setMockInitialValues({'startupUpdates': false});
      await tester.pumpWidget(MainApp(session: session, updateJob: updater));
      await tester.tap(find.text('版本与更新'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('启动时自动下载更新'), findsOneWidget);
      session.gate!.complete();
      await tester.pumpAndSettle();
      expect(updater.startupEnabled, isFalse);
      expect(updater.starts, 0);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(updater.starts, 1);
      expect(updater.installs, 0);
    },
  );
  testWidgets('a launch hidden during initialization checks once on show', (
    tester,
  ) async {
    final updater = _ReadyJob(session, Target.android);
    session.gate = Completer<void>();
    await tester.pumpWidget(MainApp(session: session, updateJob: updater));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    session.gate!.complete();
    await tester.pumpAndSettle();
    expect(updater.starts, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(updater.starts, 1);
    expect(updater.installs, 0);
  });
  test(
    'confirmation rejects a changed cached APK and never installs it',
    () async {
      await http.runWithClient(() async {
        final updater = job(Target.android);
        await updater.onStartup();
        expect(updater.ready, isNotNull);
        await root.listSync().whereType<File>().single.writeAsBytes([7]);
        await expectLater(
          updater.run(true, progress),
          throwsA(same(untrusted)),
        );
        expect(native, isNot(contains('install')));
        expect(root.listSync(), isEmpty);
      }, feed.client);
    },
  );
  test('successful manual check clears a skipped startup notice', () async {
    await http.runWithClient(() async {
      final updater = job(Target.android, network: Stream.value(false));
      await updater.onStartup();
      expect(updater.startupNote, isNotNull);
      await updater.run(false, progress);
      expect(updater.startupNote, isNull);
    }, feed.client);
  });
  for (final target in [Target.android, Target.installed, Target.portable]) {
    testWidgets(
      '$target later keeps the download and only explicit install starts handoff',
      (tester) async {
        final updater = _ReadyJob(session, target);
        await tester.pumpWidget(MainApp(session: session, updateJob: updater));
        await tester.pumpAndSettle();
        expect(updater.starts, 1);
        expect(updater.installs, 0);
        await tester.tap(find.text('查看更新'));
        await tester.pumpAndSettle();
        expect(find.text('更新已下载并校验'), findsOneWidget);
        await tester.tap(find.text('稍后'));
        await tester.pumpAndSettle();
        expect(updater.installs, 0);
        await tester.tap(find.text('版本与更新'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(target.windows ? '安装并重启 VEGA' : '安装 APK'));
        await tester.pumpAndSettle();
        expect(updater.installs, 1);
      },
    );
    test(
      '$target startup verifies its signed payload without installing, then reuses it',
      () async {
        await http.runWithClient(() async {
          final first = job(target);
          await first.onStartup();
          expect(first.ready?.version, feed.latest);
          final name = target.windows ? first.ready!.zip : first.ready!.apk;
          expect(feed.requests, [
            'latest',
            'v3.2.0',
            'SHA256SUMS',
            'SHA256SUMS.sig',
            name,
          ]);
          expect(native, isNot(contains('install')));
          expect(root.listSync().whereType<Directory>(), isEmpty);
          final next = job(target);
          await next.onStartup();
          expect(next.ready?.version, feed.latest);
          expect(feed.requests.where((r) => r == name), hasLength(1));
          expect(
            feed.requests.where((r) => r == 'SHA256SUMS.sig'),
            hasLength(2),
          );
          if (!target.windows) {
            await expectLater(
              next.run(true, progress),
              throwsA(
                isA<UpdateFailure>().having(
                  (e) => e.title,
                  'cancelled',
                  '已取消安装',
                ),
              ),
            );
            expect(native.where((s) => s == 'install'), hasLength(1));
            expect(feed.requests.where((r) => r == name), hasLength(1));
            expect(
              feed.requests.where((r) => r == 'SHA256SUMS.sig'),
              hasLength(3),
            );
          }
        }, feed.client);
      },
    );
  }
  test(
    'unsupported, unpinned, metered and locally disabled startup stays offline',
    () async {
      await http.runWithClient(() async {
        await job(Target.ios).onStartup();
        await job(Target.unknown).onStartup();
        await job(Target.installed, pin: '').onStartup();
        await job(Target.android, network: Stream.value(false)).onStartup();
        await job(Target.android).setStartupEnabled(false);
        final disabled = job(Target.android);
        await disabled.onStartup();
        expect(disabled.startupEnabled, isFalse);
        expect(feed.requests, isEmpty);
        expect(native, isEmpty);
      }, feed.client);
    },
  );
  test(
    'metered transition cancels before any payload or installation',
    () async {
      final network = StreamController<bool>();
      final firstRequest = Completer<void>();
      final resume = Completer<void>();
      await http.runWithClient(
        () async {
          final download = job(Target.android, network: network.stream);
          final done = download.onStartup();
          network.add(true);
          await firstRequest.future;
          network.add(false);
          await Future<void>.delayed(Duration.zero);
          resume.complete();
          await done;
          expect(download.ready, isNull);
          expect(native, isEmpty);
          expect(network.hasListener, isFalse);
          await network.close();
        },
        () => MockClient((request) async {
          expect(request.url.pathSegments.last, 'latest');
          firstRequest.complete();
          await resume.future;
          return http.Response(
            '',
            302,
            headers: {'location': '$releasesPage/tag/v3.2.0'},
          );
        }),
      );
    },
  );
  test(
    'bad signature, damaged payload and a withdrawn release never install',
    () async {
      await http.runWithClient(() async {
        final signature = feed.files.remove('SHA256SUMS.sig')!;
        final missing = job(Target.android);
        await missing.onStartup();
        expect(missing.ready, isNull);
        feed.files['SHA256SUMS.sig'] = List.filled(64, 0);
        final bad = job(Target.android);
        await bad.onStartup();
        expect(bad.ready, isNull);
        expect(native, isEmpty);
        feed.files['SHA256SUMS.sig'] = signature;
        feed.files['VEGA-3.2.0-Android.apk'] = [9];
        final damaged = job(Target.android);
        await damaged.onStartup();
        expect(damaged.ready, isNull);
        expect(root.listSync(), isEmpty);
        feed.files['VEGA-3.2.0-Android.apk'] = feed.android;
        final ready = job(Target.android);
        await ready.onStartup();
        expect(ready.ready, isNotNull);
        feed.latest = '3.1.0';
        await ready.run(true, progress);
        expect(native, isNot(contains('install')));
        expect(ready.ready, isNull);
      }, feed.client);
    },
  );
}
