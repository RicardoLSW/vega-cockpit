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
            expect(
              tester.takeException(),
              isNull,
              reason: '${entry.key}: $size',
            );
            for (final text in entry.value) {
              expect(
                find.textContaining(text),
                findsWidgets,
                reason: '${entry.key}: $text',
              );
            }
            expect(find.textContaining('导弹来袭，请采取对抗措施　·　舰体受击'), findsOneWidget);
            if (entry.key == 'life' || entry.key == 'mission')
              expect(
                find.textContaining('9,007,199,254,740,993'),
                remote ? findsNothing : findsWidgets,
              );
            if (entry.key == 'perf')
              expect(
                find.textContaining('private-shard'),
                remote ? findsNothing : findsOneWidget,
              );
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
