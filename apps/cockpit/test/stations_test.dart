import 'dart:io' show ProcessInfo;

import 'package:cockpit/reminders.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:cockpit/wings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Json packet(int second, [Json overrides = const {}]) => {
  'status': 'connected',
  'view': 'combat',
  'alarms': ['导弹来袭，请采取对抗措施', '舰体受击'],
  'notices': [
    if (second == 1) ...[
      {'time': 1800000001000, 'text': '诱饵弹 减少 2 · 余 0', 'alarm': false},
      {'time': 1800000001000, 'text': '导弹来袭，请采取对抗措施', 'alarm': true},
    ],
  ],
  'state': {
    'time': 1800000000000 + second * 1000,
    'game': 3,
    'key': 'A',
    'seated': true,
    'role': 1,
    'ship': '测试舰',
    'shieldPaused': true,
    'shield': 0,
    'hull': 94,
    'decoy': 0,
    'missile': true,
    'hit': true,
    'prox': false,
    'faces': [
      for (final name in ['前', '后', '左', '右'])
        {'name': name, 'value': 0, 'low': false},
    ],
    'preset': '编组甲',
    'weapons': [
      {
        'name': '粒子测试炮',
        'is_powered': true,
        'ready_to_fire': false,
        'contained_in_preset': false,
      },
    ],
    'power': {for (final k in circuits.keys) k: k != 'engines'},
    'indicators': {'thr': 5},
    'phase': 3,
    'calibration': 32,
    'spool': 100,
    'destination': '边界星',
    'quantum': 82,
    'path': ['环星', '空港'],
    'safe': false,
    'jurisdiction': '测试辖区',
    'crime': 0,
    'uec': '9007199254740993',
    'contract': {
      'title': '合成运输',
      'giver_name': '测试委托方',
      'current_objective': {'text': '收集样本'},
      'objectives_completed': 0,
      'objectives_total': 3,
      'ends_at_unix_ms': 1800000060000,
    },
    'heart': 80 + second,
    'oxygen': 0,
    'pressure': 0,
    'radiation': 0,
    'breathable': false,
    'external': -12,
    'debug': {
      'fps': 60 + second,
      'main_thread_ms': 0,
      'gpu_ms': 2.5,
      'shard_id': 'private-shard',
      'vram': {'used_mb': 0, 'budget_mb': 4096},
      'server': {'fps': 25, 'hitch_count': 0},
      'network': {
        'bits_per_second_in': 2048,
        'packet_loss_percent': 0,
        'ping_ms': 20 - second,
      },
    },
    ...overrides,
  },
};

void main() {
  test('one host edge, priority, cancellation and no game calls', () async {
    final calls = <(String, Object?)>[];
    final alerts = Reminders((method, arg) async {
      calls.add((method, arg));
      return true;
    });
    final m = ScreenModel(reminders: alerts)
      ..sendAction = (_) => fail('unsolicited action');
    addTearDown(m.dispose);
    m.receive(packet(0));
    expect(calls, isEmpty);
    alerts.setVoice(true);
    alerts.setVibration(true);
    await Future<void>.delayed(Duration.zero);
    calls.clear();
    m.receive(
      packet(0, {
        'feedback': {'gunfire': 0},
      })..['alarms'] = [],
    );
    m.receive(
      packet(1, {
        'feedback': {'gunfire': .5},
      }),
    );
    m.receive(
      packet(1, {
        'feedback': {'gunfire': .5},
      }),
    );
    m.receive(
      packet(2, {
        'feedback': {'gunfire': .8},
      }),
    );
    m.receive(
      packet(3)
        ..['notices'] = [
          {'time': 1800000003000, 'text': '舰体受击', 'alarm': true},
        ],
    );
    expect(calls, [('speak', '导弹来袭，请采取对抗措施'), ('vibrate', 80)]);
    m.receive(packet(4)..['alarms'] = ['舰体受击']);
    expect(calls.last, ('speak', null));
    m.receive(packet(5)); // Re-entry during cooldown: no new host edge.
    expect(calls.length, 3);
    m.clear('撤权');
    expect(calls.last, ('vibrate', 0));
    expect(m.live.timeline, isEmpty);
    expect(m.live.pulse, isEmpty);
  });
  testWidgets('speech timeout cancels a slow native initializer', (
    tester,
  ) async {
    final calls = <Object?>[];
    final alerts = Reminders((_, value) async {
      calls.add(value);
      if (value != null) await Future<void>.delayed(const Duration(seconds: 5));
      return true;
    });
    addTearDown(alerts.dispose);
    alerts.setVoice(true);
    await tester.pump(const Duration(seconds: 4));
    expect(alerts.voice, isFalse);
    expect(calls.last, isNull);
    await tester.pump(const Duration(seconds: 1));
  });
  test('a delayed batch does not replay cleared or stale alerts', () {
    final calls = <Object?>[];
    final alerts = Reminders((_, arg) async {
      calls.add(arg);
      return true;
    });
    final m = ScreenModel(reminders: alerts);
    addTearDown(m.dispose);
    alerts.setVoice(true);
    m.receive(packet(0));
    final old = packet(1)['notices'];
    m.receive(packet(6)..['notices'] = old);
    expect(calls, ['中文告警已开启', null]);
    m.receive(
      packet(7)
        ..['alarms'] = ['舰体受击']
        ..['notices'] = [
          {'time': 1800000006700, 'text': '导弹来袭，请采取对抗措施', 'alarm': true},
          {'time': 1800000007000, 'text': '舰体受击', 'alarm': true},
        ],
    );
    expect(calls.last, '舰体受击');
  });
  test(
    'missing hardware or offline voice leaves visual alerts intact',
    () async {
      final alerts = Reminders((_, _) async => false)
        ..setVoice(true)
        ..setVibration(true);
      addTearDown(alerts.dispose);
      await Future<void>.delayed(Duration.zero);
      expect(alerts.voice, isFalse);
      expect(alerts.vibration, isFalse);
      expect(alerts.voiceHint, contains('离线'));
      expect(alerts.vibrationHint, isNotEmpty);
    },
  );
  test('two screens share only incoming state, samples bound memory and preserve gaps', () {
    final a = ScreenModel()..select('life'), b = ScreenModel();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    for (int i = 0; i < 80; i++) {
      final p = packet(i, {if (i == 78) 'heart': null})
        ..['notices'] = [
          {'time': 1800000000000 + i * 1000, 'text': '样本 $i', 'alarm': false},
        ];
      a.receive(p);
      b.receive(p);
    }
    expect(a.station, 'life');
    expect(b.station, 'combat');
    expect(a.live.pulse.length, 60);
    expect(a.live.pulse.elementAt(58).bpm, isNull);
    expect(a.live.timeline.length, 24);
    expect(a.live.timeline.first.text, '样本 79');
    expect(a.live.timeline.toList(), b.live.timeline.toList());
    a.receive(packet(80, {'scene': 2})..['noticeGap'] = true);
    expect(a.live.timeline.single.text, contains('不完整'));
    expect(a.live.pulse.length, 1);
    b.receive({'status': 'stale'});
    expect(b.live.timeline, isEmpty);
    expect(b.live.delta, isEmpty);
    b.receive(packet(82));
    expect(b.live.pulse.length, 1);
  });
  testWidgets(
    'circuit drill-down, BPM inspection freezes only the trace and table',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final m = ScreenModel()
        ..setMotion(false)
        ..select('engineering')
        ..receive(packet(0));
      addTearDown(m.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: m, remote: true, onSettings: () {}),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('circuit-1')));
      await tester.pump();
      expect(find.textContaining('02  引擎'), findsOneWidget);
      m.select('life');
      m.receive(packet(1));
      m.receive(packet(2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('样本表'));
      await tester.pump();
      tester.widget<Slider>(find.byType(Slider)).onChanged!(0);
      await tester.pump();
      m.receive(packet(3));
      await tester.pump();
      expect(find.textContaining('检查　'), findsOneWidget);
      expect(find.textContaining('›  '), findsWidgets);
      expect(find.textContaining('   83 BPM'), findsNothing);
      expect(find.text('83 BPM'), findsWidgets);
      await tester.tap(find.text('回到实时'));
      await tester.pump();
      expect(find.textContaining('   83 BPM'), findsWidgets);
      m.receive(packet(4, {'seated': false, 'heart': null}));
      await tester.pump();
      expect(find.textContaining('等待心率样本'), findsOneWidget);
    },
  );
  if (const bool.fromEnvironment('VEGA_STATION_BENCH')) {
    testWidgets('station pump sample, synthetic 20 Hz timestamps', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final m = ScreenModel()..setMotion(false);
      addTearDown(m.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: m, remote: true, onSettings: () {}),
        ),
      );
      int i = 0;
      for (final station in [
        'combat',
        'engineering',
        'quantum',
        'mission',
        'life',
        'perf',
      ]) {
        m.select(station);
        final samples = <int>[];
        for (int j = 0; j < 110; j++, i++) {
          final frame = packet(i ~/ 20, {'time': 1800000000000 + i * 50})
            ..['notices'] = [];
          final elapsed = Stopwatch()..start();
          m.receive(frame);
          await tester.pump(const Duration(milliseconds: 50));
          if (j >= 10) samples.add(elapsed.elapsedMicroseconds);
        }
        samples.sort();
        debugPrint(
          'BENCH $station n=100 p50=${samples[49]}us p95=${samples[94]}us ${kIsWeb ? '' : 'rss=${ProcessInfo.currentRss}B'}',
        );
      }
    });
  }

  for (final remote in [false, true]) {
    testWidgets(
      'same live sequence, portrait and landscape (remote: $remote)',
      (tester) async {
        final m = ScreenModel()
          ..setMotion(false)
          ..receive(packet(0))
          ..receive(packet(1));
        addTearDown(m.dispose);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            home: Panel(model: m, remote: remote, onSettings: () {}),
          ),
        );
        for (final size in [
          const Size(1440, 900),
          const Size(1280, 800),
          const Size(800, 1280),
          const Size(360, 800),
          const Size(320, 620),
        ]) {
          await tester.binding.setSurfaceSize(size);
          for (final entry in {
            'combat': [
              '粒子测试炮',
              '不可开火',
              '未编入',
              '本屏时间轴',
              '诱饵弹 减少 2 · 余 0',
              '低盾判断已暂停',
            ],
            'engineering': ['已供电 / 已知', '严重 · 闪烁', '阻力 / 阻尼'],
            'quantum': ['目标校准', '引擎启动', '边界星', '量子燃料'],
            'mission': ['测试委托方', '收集样本', '测试辖区', '00:00:59'],
            'life': ['心率趋势', '不可呼吸', '0.00 atm', '-12.0 °C'],
            'perf': [
              '2.5 ms',
              '0.00%',
              '2048 bit/s',
              '4096 MiB',
              '↑ 1.0',
              '↓ 1.0',
            ],
          }.entries) {
            m.select(entry.key);
            await tester.pumpAndSettle();
            for (final text in entry.value) {
              expect(
                find.textContaining(text),
                findsWidgets,
                reason: '${entry.key}: $text',
              );
            }
            expect(find.textContaining('导弹来袭，请采取对抗措施　·　舰体受击'), findsOneWidget);
            if (entry.key == 'life' || entry.key == 'mission') {
              expect(
                find.textContaining('9,007,199,254,740,993'),
                remote ? findsNothing : findsWidgets,
              );
            }
            if (entry.key == 'perf') {
              expect(
                find.textContaining('private-shard'),
                remote ? findsNothing : findsOneWidget,
              );
            }
          }
        }
      },
    );
  }
  testWidgets(
    'no invented history, diagnosis, task or ETA across transitions',
    (tester) async {
      final m = ScreenModel()
        ..setMotion(false)
        ..receive(packet(1));
      addTearDown(m.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: m, remote: true, onSettings: () {}),
        ),
      );
      m.receive(packet(2, {'key': 'B', 'weapons': [], 'faces': []}));
      await tester.pump();
      expect(find.textContaining('诱饵弹 减少'), findsNothing);
      m.select('quantum');
      m.receive(
        packet(3, {'phase': 4, 'eta': 0, 'remaining': 0})..['trip'] = 0,
      );
      await tester.pump();
      expect(find.text('00:00:00'), findsOneWidget);
      expect(find.textContaining('0.0 个百分点'), findsWidgets);
      m.receive(packet(4, {'phase': 5, 'eta': 102}));
      await tester.pump();
      expect(find.text('00:01:42'), findsNothing);
      expect(find.textContaining('冷却'), findsWidgets);
      m.select('mission');
      m.receive(packet(5, {'contract': null, 'tracking': true}));
      await tester.pump();
      expect(find.textContaining('等待任务详情'), findsOneWidget);
      expect(find.text('测试委托方'), findsNothing);
      m.select('perf');
      m.receive(packet(6, {'debug': null}));
      await tester.pump();
      expect(find.textContaining('Telemetry Debug Info'), findsOneWidget);
      expect(find.textContaining('↑'), findsNothing);
      m.select(null);
      m.receive(
        packet(7, {'down': true, 'aid': 'downed', 'seated': false})
          ..['view'] = 'life',
      );
      await tester.pump();
      expect(find.textContaining('等待救援'), findsWidgets);
      m.receive(
        packet(8, {'down': false, 'aid': 'recovered', 'seated': false})
          ..['view'] = 'life',
      );
      await tester.pump();
      expect(find.textContaining('恢复行动能力（推断）'), findsWidgets);
      m.clear('撤权');
      await tester.pump();
      expect(find.textContaining('心率趋势'), findsNothing);
      m.receive(packet(9));
      await tester.pump();
      expect(find.textContaining('诱饵弹 减少'), findsNothing);
    },
  );
}
