import 'dart:async';

import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:cockpit/skyline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const data = {
  'history': [
    {'time': 1000, 'speed': 0, 'radar': 1000000, 'break': true},
    {'time': 2000, 'speed': null},
    {'time': 3000, 'speed': 93, 'break': true},
  ],
  'incident': [
    {
      'time': 3000,
      'speed': 12,
      'alarms': ['舰体受击'],
    },
  ],
  'stats': {'missiles': 0, 'uec': '99001'},
  'log': [
    {'time': 3000, 'kind': '角色', 'text': '角色倒地'},
  ],
};
void main() {
  if (const bool.fromEnvironment('VEGA_STATION_BENCH')) {
    testWidgets('09 pump sample, 61 points and 100 events', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final screen = ScreenModel()
        ..setMotion(false)
        ..select('archive')
        ..setHistory('manage');
      addTearDown(screen.dispose);
      screen.archive = (_) async => {
        'ids': [1000],
        'total': 1,
        'revision': 'bench',
        'history': [
          for (int i = 0; i < 61; i++)
            {'time': 1800000000000 + 1000 * i, 'speed': i, 'shield': 0},
        ],
        'log': [
          for (int i = 0; i < 100; i++)
            {'time': 1800000000000 - i * 50, 'kind': '角色', 'text': '进入座位'},
        ],
        'connected': true,
        'recording': true,
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      final samples = <int>[];
      for (int i = 0; i < 110; i++) {
        final stamp = Stopwatch()..start();
        screen.receive({
          'status': 'connected',
          'state': {'time': 1800000000000 + i * 50},
        });
        await tester.pump(const Duration(milliseconds: 50));
        if (i >= 10) samples.add(stamp.elapsedMicroseconds);
      }
      samples.sort();
      debugPrint('BENCH 09 n=100 p50=${samples[49]}us p95=${samples[94]}us');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'local 09 starts and stops, opens stored samples offline, verifies retention scope',
    (tester) async {
      final screen = ScreenModel()
        ..select('archive')
        ..setHistory('manage');
      addTearDown(screen.dispose);
      var recording = false, connected = true;
      Json? trim;
      screen.archive = (q) async {
        if (q['mode'] == 'start') recording = true;
        if (q['mode'] == 'stop') recording = false;
        if (q['mode'] == 'trim') trim = q;
        if (q['mode'] == 'open') return data;
        return {
          'recording': recording,
          'connected': connected,
          'ids': [1000, 900, 800, 700],
          'total': 5,
          'revision': 'four-visible',
          if (connected) ...data,
        };
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: cockpitTheme(),
          home: Panel(model: screen, remote: false, onSettings: () {}),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> choose(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await choose('开始记录');
      expect(recording, true);
      await choose('停止记录');
      expect(recording, false);
      connected = false;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('暂无实时数据'), findsOneWidget);
      await choose('查看存档');
      await choose('回放 1');
      expect(find.text('99001'), findsOneWidget);
      await choose('保留最近 3 条');
      expect(trim, isNull);
      await choose('确认删除');
      expect(trim, {
        'mode': 'trim',
        'keep': 3,
        'confirmed': true,
        'revision': 'four-visible',
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'an open index sees changes on another screen and recovers read-only polling',
    (tester) async {
      final screen = ScreenModel()
        ..select('archive')
        ..setHistory('view')
        ..setMotion(false);
      addTearDown(screen.dispose);
      var failOnce = false;
      var ids = <int>[];
      screen.archive = (q) async {
        if (failOnce) {
          failOnce = false;
          throw TimeoutException('synthetic');
        }
        if (q['mode'] == 'current') return {...data, 'connected': true};
        expect(q['mode'], 'index');
        return {'ids': ids};
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: cockpitTheme(),
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看存档'));
      await tester.pumpAndSettle();
      expect(find.text('回放 1'), findsNothing);
      Future<void> tick() async {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      }

      ids = [1000];
      await tick();
      expect(find.text('回放 1'), findsOneWidget);
      failOnce = true;
      await tick();
      expect(find.textContaining('读取中断'), findsOneWidget);
      ids = [2000, 1000];
      await tick();
      expect(find.text('回放 2'), findsOneWidget);
      expect(find.textContaining('读取中断'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final (button, keep) in [('保留最近 3 条', 3), ('清空记录', 0)]) {
    testWidgets('09: $button uses one catalog for stop and deletion consent', (
      tester,
    ) async {
      final screen = ScreenModel()
        ..setMotion(false)
        ..select('archive')
        ..setHistory('manage');
      addTearDown(screen.dispose);
      final deletes = <Json>[];
      var recording = true, total = 5;
      screen.archive = (q) async {
        switch (q['mode']) {
          case 'current':
            // Another screen changes recording between sample and index.
            return {...data, 'connected': true, 'recording': !recording};
          case 'index':
            return {
              'ids': [5, 4, 3, 2, 1],
              'total': total,
              'revision': 'catalog', // Even a repeated version must be safe.
              'recording': recording,
              'connected': true,
            };
          case 'trim':
            deletes.add(q);
            return {'recording': false};
          default:
            fail('unexpected archive operation');
        }
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: cockpitTheme(),
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      Future<void> tick() async {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      }

      expect(find.textContaining('主机正在记录'), findsOneWidget);
      await press(button);
      final warning = keep == 0 ? '停止记录并永久删除全部 5 条' : '停止记录并保留 3 条可见航程，删除 2 条';
      expect(find.textContaining(warning), findsOneWidget);
      await tick();
      expect(find.text('停止记录并删除'), findsOneWidget);
      recording = false;
      await tick();
      expect(find.text('未在记录'), findsOneWidget);
      expect(find.text('取消'), findsNothing);
      await press(button);
      expect(find.text('确认删除'), findsOneWidget);
      recording = true;
      await tick();
      expect(find.text('取消'), findsNothing);
      await press(button);
      total++;
      await tick();
      expect(find.text('取消'), findsNothing);
      expect(deletes, isEmpty);
      await press(button);
      await press('停止记录并删除');
      expect(deletes.single, {
        'mode': 'trim',
        'keep': keep,
        'confirmed': true,
        'revision': 'catalog',
      });
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'confirmation tracks live samples and invalidates on directory changes',
    (tester) async {
      final screen = ScreenModel()
        ..setMotion(false)
        ..select('archive')
        ..setHistory('manage');
      addTearDown(screen.dispose);
      var ids = [4, 3, 2];
      var online = true, samples = 0, failed = false;
      final deletes = <Json>[];
      screen.archive = (q) async {
        if (failed) throw TimeoutException('synthetic');
        if (q['mode'] == 'trim') deletes.add(q);
        if (q['mode'] == 'current') {
          return {
            'connected': online,
            'recording': true,
            if (online)
              'history': [
                {'time': 1000, 'speed': ++samples},
              ],
          };
        }
        return {
          'ids': ids,
          'total': ids.length + 2,
          'revision': ids.join('-'),
          'connected': online,
          'recording': true,
        };
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: cockpitTheme(),
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      Future<void> tick() async {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      }

      await press('保留最近 3 条');
      expect(find.text('确认删除'), findsNothing);
      ids = [5, 4, 3, 2];
      await tick();
      await press('保留最近 3 条');
      expect(find.textContaining('保留 3 条可见航程，删除 1 条'), findsOneWidget);
      final start = samples;
      for (var i = 0; i < 5; i++) {
        await tick();
      }
      expect(samples, greaterThanOrEqualTo(start + 5));
      expect(find.text('$samples m/s'), findsOneWidget);
      online = false;
      await tick();
      expect(find.text('实时采样'), findsNothing);
      expect(find.text('$samples m/s'), findsNothing);
      online = true;
      await press('取消');
      expect(find.text('实时采样'), findsOneWidget);
      await press('清空记录');
      expect(find.textContaining('删除全部 6 条'), findsOneWidget);
      ids = [6, 4, 3, 2];
      await tick();
      expect(find.text('确认删除'), findsNothing);
      expect(find.textContaining('重新确认'), findsOneWidget);
      expect(deletes, isEmpty);
      await press('冻结回放');
      await press('清空记录');
      await press('返回实时');
      expect(find.text('确认删除'), findsNothing);
      await press('清空记录');
      failed = true;
      await tick();
      expect(find.textContaining('目录或记录状态已变化'), findsNothing);
      expect(find.text('确认删除'), findsNothing);
      failed = false;
      await tick();
      await press('清空记录');
      screen.setHistory('revoked');
      await tester.pumpAndSettle();
      expect(find.text('确认删除'), findsNothing);
      expect(deletes, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'refusal, re-application, view-only empty list, failure and revocation are distinct',
    (tester) async {
      final screen = ScreenModel()
        ..setMotion(false)
        ..select('archive')
        ..setHistory('locked');
      addTearDown(screen.dispose);
      var asked = 0, failRead = false;
      screen.archive = (q) async {
        if (q['mode'] == 'request') asked++;
        if (q['mode'] == 'index' && failRead) throw const LinkError('读取测试失败');
        return {'ids': <int>[], 'recording': false};
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: cockpitTheme(),
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('申请查看历史'), findsOneWidget);
      screen.setHistory('requested');
      await tester.pumpAndSettle();
      expect(find.textContaining('已申请'), findsOneWidget);
      screen.setHistory('denied');
      await tester.pumpAndSettle();
      expect(find.textContaining('申请未通过'), findsOneWidget);
      expect(asked, 0);
      await tester.tap(find.text('重新申请'));
      await tester.pumpAndSettle();
      expect(asked, 1);
      screen.setHistory('view');
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看存档'));
      await tester.pumpAndSettle();
      expect(find.textContaining('电脑或已获管理权限的设备'), findsOneWidget);
      failRead = true;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.textContaining('读取中断'), findsOneWidget);
      expect(find.textContaining('暂无存档'), findsNothing);
      screen.setHistory('revoked');
      await tester.pumpAndSettle();
      expect(find.textContaining('历史访问已结束'), findsOneWidget);
      expect(asked, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final size in const [Size(360, 740), Size(800, 1280)]) {
    testWidgets(
      'sticky replay, inline detail and live alarms survive long scroll $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final screen = ScreenModel()
          ..setMotion(false)
          ..select('archive')
          ..setHistory('view');
        addTearDown(screen.dispose);
        screen.receive({
          'status': 'connected',
          'state': {'time': 75000},
          'alarms': ['近地下降过快'],
        });
        final rows = [
          for (int i = 0; i < 72; i++)
            {'time': i * 1000, 'speed': i, 'radar': 100 + i},
        ];
        screen.archive = (_) async => {
          'connected': true,
          'history': rows.take(61).toList(),
          'incident': rows,
          'log': [
            for (int i = 0; i < 100; i++)
              {
                'time': i * 1000,
                'kind': '告警',
                'text': i == 99 ? '导弹来袭' : '事件 $i',
              },
          ],
        };
        await tester.pumpWidget(
          MaterialApp(
            theme: cockpitTheme(),
            home: Panel(model: screen, remote: true, onSettings: () {}),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> press(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await press(find.text('事故片段'));
        await press(find.text('样本表'));
        await press(find.textContaining('　35 m/s'));
        expect(find.textContaining('135.0 m').hitTestable(), findsOneWidget);
        await press(find.textContaining('全部 100 条事件'));
        await tester.ensureVisible(find.text('导弹来袭'));
        await tester.pumpAndSettle();
        expect(find.text('导弹来袭').hitTestable(), findsOneWidget);
        expect(find.textContaining('历史回放').hitTestable(), findsOneWidget);
        expect(find.textContaining('样点 ').hitTestable(), findsOneWidget);
        expect(find.text('查看 ›').hitTestable(), findsOneWidget);
        await tester.tap(find.text('返回实时').hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('历史回放'), findsNothing);
        expect(find.text('实时采样').hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    '09 plot: vertical scrolling and cancellation never select a sample',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(800, 720);
      addTearDown(tester.view.reset);
      var reads = 0;
      final screen = ScreenModel()
        ..select('archive')
        ..setMotion(false)
        ..setHistory('view');
      screen.archive = (query) async {
        if (query['mode'] == 'index') return {'ids': <int>[]};
        expect(query['mode'], 'current');
        reads++;
        return {...data, 'connected': true};
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: cockpitTheme(),
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final curve = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '速度 m/s，按样点从旧到新',
      );
      Future<Rect> bounds() async {
        await tester.ensureVisible(curve);
        await tester.pumpAndSettle();
        return tester.getRect(curve);
      }

      Future<void> scrollAndCancel() async {
        final area = await bounds();
        final drag = await tester.startGesture(area.center);
        await tester.pump(const Duration(milliseconds: 150));
        await drag.moveBy(const Offset(0, -30));
        await drag.moveBy(const Offset(0, -70));
        await drag.up();
        await tester.pumpAndSettle();
        expect(tester.getRect(curve).top, lessThan(area.top));
        final touch = await tester.startGesture((await bounds()).center);
        await tester.pump(const Duration(milliseconds: 150));
        await touch.cancel();
        await tester.pumpAndSettle();
        // UIKit can also interrupt a drag after it wins the gesture arena.
        final interrupted = await tester.startGesture((await bounds()).center);
        await interrupted.moveBy(const Offset(48, 0));
        await tester.pump();
        expect(find.textContaining('2 / 3'), findsOneWidget);
        final other = await tester.startGesture(tester.getCenter(curve));
        await other.up();
        await interrupted.cancel();
        await tester.pumpAndSettle();
      }

      await scrollAndCancel();
      expect(find.text('历史回放'), findsNothing);
      expect(find.text('实时采样'), findsOneWidget);
      final previous = reads;
      await tester.pump(const Duration(seconds: 1));
      expect(reads, greaterThan(previous));
      await tester.tapAt((await bounds()).centerLeft + const Offset(8, 0));
      await tester.pumpAndSettle();
      expect(find.text('历史回放'), findsOneWidget);
      expect(find.textContaining('1 / 3'), findsOneWidget);
      await scrollAndCancel();
      expect(find.textContaining('1 / 3'), findsOneWidget);
      final area = await bounds();
      await tester.dragFrom(area.center, Offset(area.width * .45, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('3 / 3'), findsOneWidget);
      expect(find.text('93 m/s'), findsOneWidget);
      expect(find.text('返回实时').hitTestable(), findsOneWidget);
      screen.setHistory('revoked');
      await tester.pumpAndSettle();
      expect(curve, findsNothing);
      expect(find.text('历史回放'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      screen.dispose();
    },
  );

  for (final size in const [Size(1440, 900), Size(800, 1280), Size(360, 740)]) {
    testWidgets('09 replay is isolated, draggable, revocable at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final calls = <Json>[];
      final screen = ScreenModel()
        ..select('archive')
        ..setMotion(false);
      screen.receive({
        'status': 'connected',
        'state': {'time': 4500, 'speed': 100},
      });
      final late = Completer<Json>();
      screen.sendAction = (_) => throw StateError('no gameplay in replay');
      screen.archive = (query) async {
        calls.add(query);
        return switch (query['mode']) {
          'current' => data,
          'open' => late.future,
          _ => {
            'ids': [1000],
            'total': 1,
            'revision': 'one-visible',
            'recording': false,
          },
        };
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: cockpitTheme(),
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      Future<void> press(String label) async {
        final text = find.text(label).first;
        await tester.ensureVisible(text);
        await tester.pumpAndSettle();
        await tester.tap(text);
        await tester.pumpAndSettle();
      }

      expect(calls, isEmpty);
      screen.setHistory('locked');
      await tester.pumpAndSettle();
      await press('申请查看历史');
      expect(calls.single['mode'], 'request');
      screen.setHistory('view');
      await tester.pumpAndSettle();
      expect(find.text('角色倒地'), findsOneWidget);
      expect(find.textContaining('99001'), findsNothing);
      expect(find.text('开始记录'), findsNothing);
      await press('冻结回放');
      expect(find.textContaining('历史回放'), findsWidgets);
      final slider = find.byType(Slider);
      await tester.ensureVisible(slider);
      await tester.drag(slider, const Offset(-1600, 0));
      await tester.pumpAndSettle();
      expect(find.text('0 m/s'), findsWidgets);
      expect(find.textContaining('1000000'), findsNothing);
      await press('事故片段');
      expect(find.textContaining('舰体受击'), findsWidgets);
      expect(screen.frame.state['speed'], 100);
      await press('返回实时');
      await press('样本表');
      await press('收起样本');
      screen.setHistory('manage');
      await tester.pumpAndSettle();
      await press('清空记录');
      await press('取消');
      expect(calls.where((c) => c['mode'] == 'trim'), isEmpty);
      await press('清空记录');
      await press('确认删除');
      expect(calls.where((c) => c['mode'] == 'trim').single['confirmed'], true);
      await press('查看存档');
      await press('回放 1');
      expect(calls.last['id'], 1000);
      screen.setHistory('locked');
      late.complete(data);
      await tester.pumpAndSettle();
      expect(find.text('角色倒地'), findsNothing);
      expect(find.text('申请查看历史'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      screen.dispose();
    });
  }
}
