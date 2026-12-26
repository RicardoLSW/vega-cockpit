import 'dart:io' show ProcessInfo;

import 'package:cockpit/main.dart';
import 'package:cockpit/remote.dart';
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

// Use the production app shell without OS startup, credentials or sockets.
class _ReviewSession extends Session {
  // This fixture represents a paired display, even on a Windows test runner.
  @override
  bool get desktop => false;

  @override
  Future<void> startup([LocalHost? pipe]) async {}
}

void main() {
  Future<ScreenModel> cockpit(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = _ReviewSession()..active = true;
    final screen = session.screen
      ..setMotion(false)
      ..sendAction = (_) => fail('station navigation sent a game action');
    await tester.pumpWidget(MainApp(session: session));
    return screen;
  }

  Future<void> open(WidgetTester tester, String label) async {
    final link = find.text(label).last;
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
  }

  testWidgets('portrait tablet keeps related readings side by side', (
    tester,
  ) async {
    final m = await cockpit(tester, size: const Size(800, 1280));
    for (final (station, left, right) in [
      ('combat', '威胁与对抗措施', '舰体与护盾'),
      ('engineering', '供电回路', '回路索引'),
      ('perf', '客户端', '服务器'),
      ('flight', '个人状态', '外部环境'),
    ]) {
      m.select(station);
      m.receive(
        packet(0, {'seated': station != 'flight', 'movement': 1})
          ..['alarms'] = [],
      );
      await tester.pumpAndSettle();
      final a = tester.getCenter(find.text(left));
      final b = tester.getCenter(find.text(right));
      expect(a.dx, lessThan(b.dx), reason: station);
      expect(a.dy, closeTo(b.dy, 2), reason: station);
      if (station == 'combat') {
        final weapon = tester.getCenter(find.text('粒子测试炮'));
        final ready = tester.getCenter(find.text('不可开火'));
        expect(weapon.dy, closeTo(ready.dy, 2));
        expect(ready.dx, greaterThan(400));
      }
    }
  });

  testWidgets(
    'wide stations use the available height without hiding lower readings',
    (tester) async {
      final m = await cockpit(tester, size: const Size(1440, 900));
      m.receive(packet(0)..['alarms'] = []);
      for (final (station, last) in [
        ('combat', '总盾'),
        ('engineering', '失速振动'),
        ('perf', '本屏样本数'),
      ]) {
        m.select(station);
        await tester.pumpAndSettle();
        final label = find.text(last);
        expect(label.hitTestable(), findsOneWidget, reason: station);
        final top = tester.getBottomLeft(find.text('已固定')).dy;
        final bottom = tester.getTopLeft(find.text('驾驶舱')).dy;
        expect(
          tester.getCenter(label).dy,
          greaterThan(top + (bottom - top) * .73),
          reason: station,
        );
      }
    },
  );

  testWidgets(
    'a cleared station offers connection settings without stale readings',
    (tester) async {
      final m = await cockpit(tester, size: const Size(360, 640));
      m.receive(packet(0));
      await tester.pump();
      m.receive({'status': 'disconnected', 'linkDetail': 'permission'});
      await tester.pumpAndSettle();
      expect(find.text('粒子测试炮'), findsNothing);
      expect(find.textContaining('本地网络'), findsOneWidget);
      await tester.tap(find.text('连接设置'));
      await tester.pumpAndSettle();
      expect(find.text('本屏 · 连接设置'), findsOneWidget);
    },
  );

  testWidgets('power icons are spaced, inspectable and link to engineering', (
    tester,
  ) async {
    final m = await cockpit(tester, size: const Size(1920, 1080));
    m.select('flight');
    m.receive(packet(0)..['alarms'] = []);
    await tester.pumpAndSettle();
    final weapon = find.bySemanticsLabel('武器 · 已供电');
    final engine = find.bySemanticsLabel('引擎 · 未供电');
    expect(
      tester.getCenter(engine).dx - tester.getCenter(weapon).dx,
      greaterThanOrEqualTo(44),
    );
    expect(tester.getCenter(engine).dy, tester.getCenter(weapon).dy);
    expect(find.bySemanticsLabel('冷却 · 已供电').hitTestable(), findsOneWidget);
    expect(find.text('引擎'), findsNothing);
    await tester.tap(engine);
    await tester.pumpAndSettle();
    expect(find.text('引擎 · 未供电'), findsOneWidget);
    expect(m.station, 'flight');
    await tester.tap(find.byTooltip('查看供电回路 · 7 / 7 已知'));
    await tester.pumpAndSettle();
    expect(m.station, 'engineering');
    expect(find.text('回路索引'), findsOneWidget);
  });

  testWidgets(
    'phone compares both FPS readings and game latency above details',
    (tester) async {
      final m = await cockpit(tester, size: const Size(320, 620));
      m.select('perf');
      m.receive(packet(0));
      m.receive(packet(1));
      await tester.pumpAndSettle();
      for (final value in ['61.0 FPS', '25.0 FPS', '19.0 ms']) {
        final reading = find.text(value);
        expect(reading.hitTestable(), findsOneWidget);
        expect(
          tester.getCenter(reading).dy,
          lessThan(tester.getCenter(find.text('帧时间')).dy),
        );
      }
    },
  );

  testWidgets(
    'tablet exposes lamps beside feedback and respects manual collapse',
    (tester) async {
      final m = await cockpit(tester, size: const Size(800, 1280));
      m.select('engineering');
      m.receive(packet(0));
      await tester.pumpAndSettle();
      expect(find.textContaining('PWR  电源'), findsOneWidget);
      await open(tester, '收起其余指示灯');
      m.receive(packet(1));
      await tester.pumpAndSettle();
      expect(find.textContaining('PWR  电源'), findsNothing);
      expect(find.textContaining('THR  推进'), findsOneWidget);
    },
  );

  testWidgets('R5 A: pinned station stays put until the scene link is tapped', (
    tester,
  ) async {
    final m = await cockpit(tester);
    for (final (scene, ids, next, button)
        in <(Json, List<String>, String, String)>[
          (
            {'movement': 1, 'seated': false},
            ['combat', 'engineering'],
            'flight',
            '查看当前场景',
          ),
          ({'down': true}, ['combat', 'engineering'], 'flight', '查看当前场景'),
          ({'role': 2}, ['engineering'], 'combat', '查看当前场景'),
          ({'game': 1}, ['combat', 'engineering', 'flight'], 'perf', '查看性能'),
        ]) {
      for (final id in ids) {
        m.select(id);
        m.receive(packet(0, scene)..['alarms'] = []);
        await tester.pump();
        expect(m.station, id);
        expect(find.text(button), findsOneWidget);
        expect(find.text('供电回路'), findsNothing);
        await open(tester, button);
        expect(m.station, next);
        if (next == 'combat') expect(find.text('粒子测试炮'), findsOneWidget);
      }
    }
    m.select('engineering');
    m.receive(packet(1, {'power': {}}));
    await tester.pump();
    expect(find.text('供电回路'), findsOneWidget);
    expect(find.text('— 未提供'), findsWidgets);
  });
  testWidgets(
    'R5 B: first alarm target differs from follow; a tap opens the actual section',
    (tester) async {
      final m = await cockpit(tester, size: const Size(390, 844));
      for (final (alarm, station, visible) in [
        ('诱饵弹余量低', 'combat', '诱饵弹'),
        ('武器系统未供电', 'engineering', '03  武器'),
        ('血氧过低', 'flight', '血氧'),
        ('量子航行即将抵达', 'flight', '距抵达'),
        ('近地下降过快', 'flight', '进近辅助'),
        ('后盾过低', 'combat', '舰体与护盾'),
        ('导弹来袭，请采取对抗措施', 'combat', '来袭导弹'),
      ]) {
        m.select('perf');
        m.receive(
          packet(1, {
              'phase': alarm == '量子航行即将抵达' ? 4 : 2,
              'approach': alarm == '近地下降过快',
              'decoy': 3,
              'power': {'weapons': false},
            })
            ..['view'] = 'flight'
            ..['alarms'] = [alarm],
        );
        await tester.pumpAndSettle();
        expect(m.station, 'perf');
        await open(tester, '查看 ›');
        expect(m.station, station, reason: alarm);
        expect(find.text(visible), findsWidgets);
        if (alarm == '诱饵弹余量低') {
          expect(find.text('诱饵弹').hitTestable(), findsOneWidget);
        }
        m.select(null);
        expect(m.station, 'flight');
      }
      m.select('perf');
      m.receive(
        packet(2)
          ..['view'] = 'flight'
          ..['alarms'] = ['生命值过低', '接近警告'],
      );
      await tester.pumpAndSettle();
      await open(tester, '查看 ›');
      expect(m.station, 'flight');
    },
  );
  for (final size in const [Size(390, 844), Size(800, 680), Size(1280, 800)]) {
    testWidgets('weapon power alarm opens the usable seat detail at $size', (
      tester,
    ) async {
      final m = await cockpit(tester, size: size);
      for (final seat in <Json>[
        {'turret': true},
        {'role': 2},
        {'role': 1, 'pilot': true},
      ]) {
        final pilot = seat['pilot'] == true;
        m.select(seat['turret'] == true ? 'combat' : 'perf');
        m.receive(
          packet(2, {
            ...seat,
            'power': {'weapons': false},
            'weapons': [
              {'name': '炮塔测试炮', 'is_powered': false},
            ],
          })..['alarms'] = ['武器系统未供电'],
        );
        await tester.pumpAndSettle();
        await open(tester, '查看 ›');
        expect(m.station, pilot ? 'engineering' : 'combat');
        expect(find.textContaining('暂不可用'), findsNothing);
        if (pilot) {
          expect(find.text('03  武器'), findsOneWidget);
        } else {
          expect(find.text('武器编组').hitTestable(), findsOneWidget);
          expect(find.text('未供电').hitTestable(), findsOneWidget);
        }
      }
    });
  }
  testWidgets('turret recovery does not repeat an earlier alarm jump', (
    tester,
  ) async {
    final m = await cockpit(tester, size: const Size(390, 844));
    void turret(int second, {bool down = false}) => m.receive(
      packet(second, {
        'turret': true,
        'down': down,
        'power': {'weapons': false},
      })..['alarms'] = ['武器系统未供电'],
    );
    turret(1);
    await tester.pumpAndSettle();
    expect(find.text('诱饵弹').hitTestable(), findsOneWidget);
    await open(tester, '查看 ›');
    expect(find.text('武器编组').hitTestable(), findsOneWidget);
    turret(2, down: true);
    await tester.pumpAndSettle();
    turret(3);
    await tester.pumpAndSettle();
    expect(find.text('诱饵弹').hitTestable(), findsOneWidget);
    await open(tester, '查看 ›');
    expect(find.text('武器编组').hitTestable(), findsOneWidget);
  });
  testWidgets(
    'R5 C: stock shares the first row, zero is not missing, cockpit shortcut only navigates',
    (tester) async {
      final m = await cockpit(tester, size: const Size(390, 844));
      m.receive(packet(0)..['alarms'] = ['诱饵弹余量低']);
      await tester.pumpAndSettle();
      final decoy = find.text('诱饵弹'), noise = find.text('噪声场');
      expect(tester.getCenter(decoy).dy, tester.getCenter(noise).dy);
      expect(
        tester.getCenter(decoy).dy,
        lessThan(tester.getCenter(find.text('来袭导弹')).dy),
      );
      expect(find.text('0').hitTestable(), findsWidgets);
      expect(find.text('—').hitTestable(), findsWidgets);
      expect(find.text('余量低'), findsOneWidget);
      await open(tester, '前往驾驶舱操控');
      expect(m.station, 'flight');
      expect(m.pending, isFalse);
    },
  );
  testWidgets(
    'R5 D: circuit index and selection follow the panel, not telemetry updates',
    (tester) async {
      final m = await cockpit(tester);
      m.select('engineering');
      m.receive(packet(1));
      await tester.pumpAndSettle();
      for (int i = 1; i <= 9; i++) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('index-${i - 1}')),
            matching: find.text('0$i'),
          ),
          findsOneWidget,
        );
      }
      expect(find.text('01  发电机'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('circuit-1')));
      await tester.pumpAndSettle();
      expect(find.text('02  引擎'), findsOneWidget);
      expect(find.text('01  发电机'), findsNothing);
      m.receive(packet(2));
      await tester.pump();
      expect(find.text('02  引擎'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('index-8')));
      await tester.pumpAndSettle();
      expect(find.text('09  盾发射器'), findsOneWidget);
      expect(find.textContaining('THR').hitTestable(), findsOneWidget);
      expect(find.textContaining('阻力 / 阻尼'), findsOneWidget);
    },
  );
  testWidgets(
    'on foot prioritizes hazards and tasks, separates local readings from environment',
    (tester) async {
      final m = await cockpit(tester, size: const Size(1440, 900));
      m.select('flight');
      for (final size in const [
        Size(1440, 900),
        Size(800, 1280),
        Size(390, 844),
        Size(320, 568),
      ]) {
        await tester.binding.setSurfaceSize(size);
        m.receive(
          packet(1, {
            'seated': false,
            'movement': 1,
            'intoxication': 0,
            'radiation': .014,
            'breathable': true,
            'temperature': 36.7,
          })..['alarms'] = [],
        );
        await tester.pumpAndSettle();
        double y(String text) => tester.getCenter(find.text(text)).dy;
        expect(find.text('81 BPM'), findsOneWidget);
        expect(find.text('清醒'), findsOneWidget);
        expect(find.text('0.014'), findsOneWidget);
        expect(y('0.014'), greaterThan(y('外部环境')));
        expect(y('环星 / 空港'), greaterThan(y('所在区域')));
        expect(find.byTooltip('自定义操控台'), findsNothing);
        if (size.width <= 680 || size.width >= 1020) {
          expect(y('收集样本'), lessThan(y('心率趋势')));
        }
        m.receive(
          packet(2, {
            'seated': false,
            'movement': 2,
            'down': true,
            'aid': 'downed',
            'breathable': false,
            'contract': null,
            'tracking': true,
          })..['alarms'] = [],
        );
        await tester.pumpAndSettle();
        expect(find.text('角色倒地 · 等待救援').hitTestable(), findsOneWidget);
        expect(find.text('! 大气不可呼吸').hitTestable(), findsOneWidget);
        expect(y('! 大气不可呼吸'), lessThan(y('个人状态')));
        expect(find.text('等待任务详情'), findsOneWidget);
        expect(find.text('收集样本'), findsNothing);
        m.receive(
          packet(3, {
            'seated': false,
            'movement': 2,
            'breathable': null,
            'radiation': null,
            'intoxication': null,
            'path': [],
            'contract': null,
          })..['alarms'] = [],
        );
        await tester.pumpAndSettle();
        expect(find.text('大气未知'), findsOneWidget);
        expect(find.text('大气可呼吸'), findsNothing);
        expect(find.text('! 大气不可呼吸'), findsNothing);
        expect(find.text('环星 / 空港'), findsNothing);
        expect(find.text('未收到追踪任务'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'contract survives travel and stays visible on foot until revision changes',
    (tester) async {
      final m = await cockpit(tester);
      m.select('flight');
      for (final seated in [true, false]) {
        for (final phase in [3, 4, 5]) {
          m.receive(
            packet(phase, {
              'phase': phase,
              'eta': 18,
              'seated': seated,
              'movement': seated ? 3 : 1,
            }),
          );
          await tester.pumpAndSettle();
          for (final text in [
            '合成运输',
            '收集样本',
            '已完成 0 / 3',
            if (!seated) '测试辖区',
          ]) {
            expect(find.text(text), findsOneWidget);
          }
          if (!seated) {
            expect(find.text('禁火区'), findsOneWidget);
            expect(
              tester.getTopLeft(find.textContaining('不可呼吸').first).dy,
              lessThan(tester.getTopLeft(find.text('合成运输')).dy),
            );
          }
        }
        m.receive(packet(6, {'contract': null, 'tracking': true}));
        await tester.pump();
        expect(find.text('合成运输'), findsNothing);
        expect(find.text('等待任务详情'), findsOneWidget);
      }
      expect(m.station, 'flight');
    },
  );
  testWidgets(
    'R5 P2: separate visible completion, sampled BPM and game ping from the link',
    (tester) async {
      final m = await cockpit(tester);
      final p = packet(0, {});
      p['state']['contract'].remove('ends_at_unix_ms');
      m.select('flight');
      m.receive(p);
      await tester.pump();
      for (final text in ['已完成 0 / 3', '当前目标', '无时限']) {
        expect(find.text(text), findsWidgets);
      }
      m.receive(packet(1, {'seated': false, 'movement': 1}));
      await tester.pump();
      expect(find.textContaining('最近采样'), findsOneWidget);
      m.select('perf');
      await tester.pump();
      expect(find.text('游戏网络延迟'), findsOneWidget);
      expect(find.text('本屏接收'), findsOneWidget);
      expect(find.textContaining('本屏样本数'), findsWidgets);
      expect(find.textContaining('↑'), findsNothing);
    },
  );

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
    final a = ScreenModel()..select('flight'), b = ScreenModel();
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
    expect(a.station, 'flight');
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
      m.select('flight');
      m.receive(packet(1, {'seated': false}));
      m.receive(packet(2, {'seated': false}));
      await tester.pumpAndSettle();
      await tester.tap(find.text('样本表'));
      await tester.pump();
      tester.widget<Slider>(find.byType(Slider)).onChanged!(0);
      await tester.pump();
      m.receive(packet(3, {'seated': false}));
      await tester.pump();
      expect(find.textContaining('检查　'), findsOneWidget);
      expect(find.textContaining('›  '), findsWidgets);
      expect(find.textContaining('   83 BPM'), findsNothing);
      expect(find.text('83 BPM'), findsWidgets);
      await tester.tap(find.text('回到实时'));
      await tester.pump();
      expect(find.textContaining('   83 BPM'), findsWidgets);
      m.receive(packet(4, {'seated': false, 'heart': null, 'scene': 2}));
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
      for (final station in stations.keys) {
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
            'flight': ['目标校准', '引擎启动', '边界星', '82%', '收集样本', '本地截止', '血氧'],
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
            expect(find.textContaining('未共享'), findsNothing);
            expect(find.textContaining('距截止'), findsNothing);
            expect(find.textContaining('推算'), findsNothing);
            expect(find.textContaining('估算'), findsNothing);
            if (entry.key == 'flight') {
              expect(
                find.textContaining('9,007,199,254,740,993'),
                findsWidgets,
              );
            }
            if (entry.key == 'perf') {
              expect(find.textContaining('private-shard'), findsOneWidget);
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
      m.select('flight');
      m.receive(
        packet(3, {'phase': 4, 'eta': 0, 'remaining': 0})..['trip'] = 0,
      );
      await tester.pump();
      expect(find.text('00:00:00'), findsOneWidget);
      expect(find.textContaining('航段消耗'), findsNothing);
      expect(find.text('本地抵达'), findsNothing);
      m.select('combat');
      m.receive(packet(3, {'shieldPaused': false, 'recovery': 1.5}));
      await tester.pump();
      expect(find.textContaining('总盾变化'), findsNothing);
      m.select('flight');
      m.receive(packet(4, {'phase': 5, 'eta': 102}));
      await tester.pump();
      expect(find.text('00:01:42'), findsNothing);
      expect(find.textContaining('冷却'), findsWidgets);
      m.select('flight');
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
