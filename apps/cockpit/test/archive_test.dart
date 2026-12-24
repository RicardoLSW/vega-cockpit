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
          'ids': [1000],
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
      expect(trim, {'mode': 'trim', 'keep': 3, 'confirmed': true});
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
