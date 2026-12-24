// Exercise the shipping MainApp and real Remote client, not tool/preview.dart.
// Only the official synthetic fixture is used. No system trust-store changes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:cockpit/deck.dart' show DeckCatalog;
import 'package:cockpit/main.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/native.dart';
import 'package:cockpit/remote.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Only this test isolate needs actual sockets instead of Flutter's HTTP 400 mock.
class _LoopbackBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

Future<void> waitFor(bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (elapsed.elapsed.inSeconds >= 23) {
      throw TimeoutException('R5 scene not received; rebuild desktop_fixture');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

void main() {
  _LoopbackBinding();
  const root = '../desktop/src-tauri/target/debug';
  const host = '$root/vega-host', fixture = '$root/examples/desktop_fixture';
  testWidgets(
    'paired MainApp: R5 quantum, same-frame descent, pinned scenes and revocation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final tablet = Session();
      tablet.screen.setMotion(false);
      final local = Session();
      final boundary = GlobalKey();
      late String id;
      late Process mock;
      late StreamIterator<String> output;
      await tester.runAsync(() async {
        for (final (family, asset) in [
          ('Vega', 'assets/NotoSansCJKsc-Bold.otf'),
          ('Arimo', 'assets/Arimo.ttf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
        }
        final home = await Directory.systemTemp.createTemp('vega-r5-');
        addTearDown(() => home.delete(recursive: true));
        final downloads = await Directory('${home.path}/Downloads').create();
        await File('${home.path}/user-dirs.dirs')
            .writeAsString('XDG_DOWNLOAD_DIR="\$HOME/Downloads"\n');
        mock = await Process.start(fixture, []);
        addTearDown(() async {
          mock.stdin.writeln('quit');
          await mock.exitCode;
        });
        output = StreamIterator(
          mock.stdout.transform(utf8.decoder).transform(const LineSplitter()),
        );
        final pass = Random.secure().nextInt(1 << 30).toString();
        mock.stdin
          ..writeln(pass)
          ..writeln('r5')
          ..writeln('counts');
        expect(await output.moveNext(), isTrue);
        final port = int.parse(output.current);
        expect(
          await output.moveNext(),
          isTrue,
          reason: 'rebuild desktop_fixture with R5 support',
        );
        final pipe = await PipeHost.start(
          host,
          environment: {
            'VEGA_DISABLE_SAVED_LINK': '1',
            'HOME': home.path,
            'XDG_CONFIG_HOME': home.path,
            'XDG_DATA_HOME': home.path,
          },
        );
        addTearDown(pipe.quit);
        addTearDown(local.dispose);
        await local.startup(pipe);
        await local.connect({
          'port': port,
          'secret': pass,
          'remember': false,
          'manual': true,
        });
        await local.share('127.0.0.1');
        final report = local.sharing!;
        final name = await pipe.request('certificate', {'id': report['id']});
        final rootCA = await File('${downloads.path}/$name').readAsBytes();
        expect(
          sha256.convert(rootCA).toString().toUpperCase(),
          report['fingerprint'],
        );
        await tablet.pair(
          report['origin'],
          rootCA,
          report['invite']['code'],
          'tablet',
        );
        await waitFor(() => tablet.remote!.proof.isNotEmpty);
        await local.manage('details');
        final device = (local.sharing!['devices'] as List).single;
        expect(device['proof'], tablet.remote!.proof);
        expect(tablet.screen.frame.state, isEmpty);
        id = device['id'];
        await local.manage('grant', id, 'flight');
        await waitFor(() => tablet.screen.frame.number('speed') != null);
        await local.manage('history_manage', id);
        await waitFor(() => tablet.screen.history == 'manage');
        await local.screen.archive!({'mode': 'start'});
        local.visibility(false);
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MainApp(session: tablet),
        ),
      );
      // Wait for the same packaged layers used at runtime before taking a
      // screenshot. pumpAndSettle alone does not await async image decoding.
      final context = tester.element(find.byType(MainApp));
      await tester.runAsync(() async {
        for (final asset in ['art/horizon.webp', 'art/planet.webp']) {
          await precacheImage(AssetImage(asset), context);
        }
      });
      Future<void> scene(bool Function(Frame) matches) async {
        await tester.runAsync(
          () => waitFor(() => matches(tablet.screen.frame)),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tablet.remote!.approved, isTrue);
        expect(tablet.screen.frame.state.keys, isNot(contains('uec')));
        expect(tablet.screen.frame.state.keys, isNot(contains('crime')));
        expect(find.byTooltip('关闭至托盘'), findsNothing);
      }

      Future<void> capture(String name) async {
        if (!const bool.fromEnvironment('VEGA_R5_PROOF')) return;
        await tester.pump();
        final layer =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await layer.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final dir = await Directory('build/p1-evidence')
              .create(recursive: true);
          await File('${dir.path}/$name.png')
              .writeAsBytes(data!.buffer.asUint8List());
        });
      }

      await scene(
        (f) =>
            f.number('speed') != null &&
            f.state['phase'] == null &&
            !f.state.containsKey('crime'),
      );
      expect(find.text('未共享'), findsNWidgets(2));
      await capture('remote');
      Future<void> station(String name, String expected) async {
        await tester.tap(find.text(stations[name]!).last);
        await tester.pumpAndSettle();
        expect(find.textContaining(expected), findsWidgets);
        expect(find.textContaining('private-test-shard'), findsNothing);
        expect(
          tablet.screen.frame.state['debug'].containsKey('shard_name'),
          isFalse,
        );
        await capture(name);
        if (name == 'engineering') {
          await tester.tap(find.byKey(const ValueKey('circuit-1')));
          await tester.pumpAndSettle();
          expect(find.text('02  引擎'), findsOneWidget);
          await capture('engineering-02');
          await tester.tap(find.text('查看全部指示灯（10）'));
          await tester.pumpAndSettle();
          expect(find.textContaining('PROX'), findsOneWidget);
          expect(find.textContaining('阻力 / 阻尼'), findsOneWidget);
        }
        if (name == 'combat' || name == 'life') {
          tester.view.physicalSize = name == 'combat'
              ? const Size(390, 844)
              : const Size(800, 1280);
          await tester.pumpAndSettle();
          expect(tablet.screen.station, name);
          expect(find.textContaining(expected), findsWidgets);
          await capture('$name-portrait');
          tester.view.physicalSize = const Size(1280, 800);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('驾驶舱').last);
        await tester.pumpAndSettle();
      }

      await station('mission', '新巴贝奇物流中心');
      await station('perf', '6144 MiB');
      await scene(
        (f) =>
            f.mode == 'align' &&
            f.progress('calibration') != null &&
            f.progress('calibration')! < 100,
      );
      expect(find.text('99%'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      await capture('align');
      expect(tablet.screen.frame.state['shieldPaused'], isTrue);
      await station('quantum', '弧光星');
      await scene(
        (f) => f.mode == 'align' && f.progress('calibration') == null,
      );
      expect(find.text('未提供目标校准进度'), findsOneWidget);
      await capture('partial');
      await scene((f) => f.mode == 'align' && f.progress('calibration') == 100);
      expect(find.textContaining('等待游戏进入航行'), findsOneWidget);
      await capture('ready');
      await scene((f) => f.mode == 'travel');
      expect(find.text('00:01:48'), findsOneWidget);
      await capture('travel');
      expect(tablet.screen.frame.state['trip'], closeTo(2, .01));
      await station('life', '心率趋势');
      await scene((f) => f.state['phase'] == 5);
      expect(find.text('量子冷却'), findsOneWidget);
      await capture('cooldown');
      await tester.tap(find.text('任务').last);
      await tester.pumpAndSettle();
      expect(tablet.screen.frame.alarms, ['诱饵弹余量低']);
      expect(tablet.screen.frame.view, 'flight');
      expect(tablet.screen.pinned, 'mission');
      await capture('alert-on-05');
      await tester.tap(find.text('查看 ›'));
      await tester.pumpAndSettle();
      expect(tablet.screen.station, 'combat');
      expect(find.text('余量低').hitTestable(), findsOneWidget);
      await tester.tap(find.text('查看动作清单'));
      await tester.pumpAndSettle();
      expect(tablet.screen.station, 'deck');
      await tester.runAsync(() async {
        mock.stdin.writeln('counts');
        expect(await output.moveNext(), isTrue);
        expect(output.current, matches(r'^1 \d+ 0$'));
      });
      await station('combat', '诱饵弹 减少 4 · 余 20');
      await station('engineering', '已供电 / 已知');
      await tester.tap(find.text('工程'));
      await tester.pumpAndSettle();
      await scene((f) => f.state['sinkWarning'] == true);
      expect(tablet.screen.station, 'engineering');
      expect(find.textContaining('24 m / −6.2 m/s　请减小下降率'), findsOneWidget);
      await capture('sink');
      await tester.tap(find.text('驾驶舱'));
      await tester.pumpAndSettle();
      for (final (reason, station, file) in [
        ('步行', 'life', 'foot'),
        ('炮塔', 'combat', 'turret'),
      ]) {
        await scene((f) => f.unavailable?.reason == reason);
        expect(tablet.screen.actions, isEmpty);
        expect(tablet.screen.pinned, 'flight');
        expect(find.text('推进储备'), findsNothing);
        await capture(file);
        await tester.tap(find.text('查看当前场景'));
        await tester.pumpAndSettle();
        expect(tablet.screen.station, station);
        if (station == 'combat') expect(find.text('脉冲炮 · 左舷'), findsOneWidget);
        await tester.tap(find.text('工程').last);
        await tester.pumpAndSettle();
        expect(tablet.screen.pinned, 'engineering');
        expect(find.text('供电回路'), findsNothing);
        await capture('engineering-$file');
        await tester.tap(find.text('查看当前场景'));
        await tester.pumpAndSettle();
        expect(tablet.screen.station, station);
        await tester.tap(find.text('驾驶舱'));
        await tester.pumpAndSettle();
      }
      await scene((f) => f.state['game'] == 1);
      expect(find.text('查看性能'), findsOneWidget);
      await tester.tap(find.text('生命').last);
      await tester.pumpAndSettle();
      expect(tablet.screen.pinned, 'life');
      await capture('life-menu');
      await tester.tap(find.text('查看性能'));
      await tester.pumpAndSettle();
      expect(tablet.screen.station, 'perf');
      await tester.tap(find.text('操控台').last);
      await tester.pumpAndSettle();
      expect(tablet.screen.actions, isEmpty);
      // The catalog loads independently of telemetry. The status strip can
      // already say 外部灯光 while the actual key is still an unknown action.
      await tester.runAsync(DeckCatalog.load);
      await scene(
        (_) =>
            tablet.screen.actions.length == 12 &&
            tablet.screen.command('v_lights', 0) != null,
      );
      final lights = find.byKey(const Key('deck-card-v_lights'));
      expect(
        find.descendant(of: lights, matching: find.text('外部灯光')),
        findsOneWidget,
      );
      await capture('deck');
      expect(tablet.screen.frame.state['switches']['lights'], isFalse);
      await tester.runAsync(() async {
        await tester.tap(lights);
        await waitFor(() => tablet.screen.receipt.contains('已受理'));
      });
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(tablet.screen.frame.state['switches']['lights'], isFalse);
      await capture('deck-receipt');
      await tester.runAsync(() async {
        final saved = await tablet.screen.archive!({'mode': 'stop'});
        expect(saved['recording'], false);
        expect(
          (await tablet.screen.archive!({'mode': 'index'}))['ids'],
          hasLength(1),
        );
        // Four visible journeys in this isolated test DB: check the exact
        // deletion preview, cancel and prove no records were removed.
        for (var i = 0; i < 3; i++) {
          await tablet.screen.archive!({'mode': 'start'});
          await tablet.screen.archive!({'mode': 'stop'});
        }
        // Route requests started during a fake-time widget build onto the
        // same real IO zone as the SSE stream, without mocking responses.
        final transport = tablet.screen.archive!;
        final io = Zone.current;
        tablet.screen.archive = (query) => io.run(() => transport(query));
      });
      // Pump the shipping station against the real TLS client. Fake frame time
      // and the socket event loop run separately under the widget binding.
      Future<void> see(String label) async {
        final started = Stopwatch()..start();
        while (find.text(label).evaluate().isEmpty &&
            started.elapsed.inSeconds < 4) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(find.text(label), findsWidgets);
      }

      await tester.tap(find.text('黑匣子').last);
      await tester.pump();
      await see('冻结回放');
      await tester.tap(find.text('保留最近 3 条'));
      await tester.pumpAndSettle();
      expect(find.textContaining('保留 3 条可见航程，删除 1 条'), findsOneWidget);
      await capture('archive-cleanup');
      await tester.tap(find.text('取消'));
      await tester.pump();
      final picker = find.widgetWithText(TextButton, '查看存档');
      final wait = Stopwatch()..start();
      while (tester.widget<TextButton>(picker).onPressed == null &&
          wait.elapsed.inSeconds < 4) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.tap(picker);
      await see('回放 4');
      await tester.tap(find.text('回放 1'));
      await see('历史回放');
      await tester.pumpAndSettle();
      await capture('archive-replay');
      tester.view.physicalSize = const Size(800, 1280);
      await tester.pumpAndSettle();
      await capture('archive-portrait');
      tester.view.physicalSize = const Size(360, 740);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('存档事件'));
      await tester.pumpAndSettle();
      expect(find.text('历史回放').hitTestable(), findsOneWidget);
      expect(find.text('返回实时').hitTestable(), findsOneWidget);
      await capture('archive-scrolled');
      await tester.runAsync(() async {
        await local.manage('history_revoke', id);
        await waitFor(() => tablet.screen.history == 'revoked');
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('历史访问已结束'), findsOneWidget);
      expect(find.text('重新申请'), findsOneWidget);
      await capture('archive-revoked');
      expect(find.text('历史回放'), findsNothing);
      expect(tablet.screen.actions, isNotEmpty);
      await tester.runAsync(() async {
        await local.manage('remove', id);
        await waitFor(() => tablet.remote!.ended);
        mock.stdin.writeln('counts');
        expect(await output.moveNext(), isTrue);
        expect(output.current, matches(r'^1 \d+ 1$'));
        await local.disconnect();
      });
      await tester.pumpAndSettle();
      expect(tablet.screen.frame.state, isEmpty);
      expect(find.text('提交配对'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
    skip:
        Platform.isWindows ||
        !File(host).existsSync() ||
        !File(fixture).existsSync(),
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
