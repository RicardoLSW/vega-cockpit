import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> sample([Map<String, dynamic> values = const {}]) => {
  'status': 'connected',
  'view': 'flight',
  'alarms': <String>[],
  'state': {
    'seated': true,
    'pilot': true,
    'ship': 'VEGA MOCK',
    'key': 'A',
    'speed': 0,
    'heading': 359,
    'time': 1000,
    ...values,
  },
};

void main() {
  test('retired stations never become a pin or a follow target', () {
    expect(stations.keys, ['flight', 'combat', 'engineering', 'perf']);
    final m = ScreenModel();
    for (final name in ['quantum', 'mission', 'life', 'deck', 'archive']) {
      m.receive(sample()..['view'] = name);
      m.select(name);
      expect(m.pinned, isNull);
      expect(m.station, 'flight');
    }
  });

  testWidgets('station navigation works without duplicate header titles', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = ScreenModel()
      ..setMotion(false)
      ..receive(sample());
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: model, remote: true, onSettings: () {}),
      ),
    );
    for (final size in [const Size(1440, 900), const Size(390, 844)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      for (final station in stations.entries) {
        await tester.tap(find.text(station.value).last);
        await tester.pumpAndSettle();
        expect(model.pinned, station.key);
        expect(
          find.textContaining(RegExp('综合驾驶舱|战斗防御|舰船工程|性能监控')),
          findsNothing,
        );
        expect(find.text('已固定').hitTestable(), findsOneWidget);
        expect(find.text('已连接').hitTestable(), findsOneWidget);
      }
    }
  });

  testWidgets('empty compact header still lets players drag the window', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(480, 640);
    addTearDown(tester.view.reset);
    final model = ScreenModel()
      ..setMotion(false)
      ..receive(sample())
      ..select('combat');
    addTearDown(model.dispose);
    var drags = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(
          model: model,
          remote: false,
          onSettings: () {},
          window: (drag: () => drags++, minimize: () {}, close: () {}),
        ),
      ),
    );
    await tester.dragFrom(const Offset(40, 24), const Offset(60, 0));
    expect(drags, 1);
  });

  testWidgets('flight header and performance agree on the current shard', (
    tester,
  ) async {
    final screen = ScreenModel()..setMotion(false);
    addTearDown(screen.dispose);
    final longName = 'DEMO-' * 22;
    const id = 'demo-shard-0123456789abcdef';
    void receive(Json debug, {String status = 'connected'}) {
      screen.receive(sample({'debug': debug})..['status'] = status);
    }

    receive({'shard_name': '  $longName  ', 'shard_id': id});
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: screen, remote: true, onSettings: () {}),
      ),
    );
    expect(find.textContaining('分片'), findsOneWidget);
    expect(find.textContaining('片区'), findsNothing);
    expect(find.textContaining('服务器'), findsNothing);
    expect(find.byTooltip(longName), findsOneWidget);
    expect(
      tester.widget<Text>(find.text(longName)).overflow,
      TextOverflow.ellipsis,
    );
    expect(find.text(id), findsNothing);
    for (final (debug, expected) in <(Json, String)>[
      ({'shard_id': id}, id),
      ({'shard_name': null, 'shard_id': ' $id '}, id),
      ({'shard_name': '', 'shard_id': id}, id),
      ({'shard_name': '   ', 'shard_id': id}, id),
      ({'shard_name': '  DEMO-07  ', 'shard_id': id}, 'DEMO-07'),
    ]) {
      receive(debug);
      screen.select('perf');
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget);
      screen.select('flight');
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget);
      expect(find.byTooltip(expected), findsOneWidget);
      expect(find.byTooltip(longName), findsNothing);
    }
    for (final value in [null, '', '   ']) {
      receive({'shard_name': value, 'shard_id': value});
      await tester.pumpAndSettle();
      final hint = find.byTooltip('未收到分片信息，请检查游戏 Debug Info');
      expect(
        find.descendant(of: hint, matching: find.text('—')),
        findsOneWidget,
      );
      expect(find.text('DEMO-07'), findsNothing);
    }
    receive({'shard_id': id});
    await tester.pumpAndSettle();
    expect(find.text(id), findsOneWidget);
    receive({'shard_id': id}, status: 'reconnecting');
    await tester.pumpAndSettle();
    expect(find.text(id), findsNothing);
    expect(find.byTooltip(id), findsNothing);
  });

  testWidgets('shard, cockpit circuits and pinned controls survive resize', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final model = ScreenModel()..motion = false;
    void frame(Json state) => model.receive(
      sample(state)
        ..['deck'] = {
          'state': 'ready',
          'epoch': 1,
          'ticket': 'sample',
          'actions': [
            {'action_name': 'v_lights'},
          ],
        },
    );
    frame({
      'debug': {'shard_name': 'sample-shard-01'},
      'power': {'shield_generators': true, 'shield_emitters': false},
      'indicators': {'qdrv': 2},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: model, remote: true, onSettings: () {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('sample-shard-01'), findsOneWidget);
    for (final label in ['武器', '引擎', '雷达', '生命维持', '冷却']) {
      expect(find.bySemanticsLabel('$label · 未知'), findsOneWidget);
    }
    expect(find.bySemanticsLabel(RegExp('牵引')), findsNothing);
    expect(find.bySemanticsLabel('护盾 · 部分供电'), findsOneWidget);
    expect(find.bySemanticsLabel('量子 · 未供电'), findsOneWidget);
    expect(find.byTooltip('查看供电回路 · 2 / 7 已知'), findsOneWidget);
    expect(find.text('黑匣子'), findsNothing);
    expect(find.byTooltip('自定义操控台'), findsOneWidget);
    for (final size in [const Size(800, 1280), const Size(390, 844)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final name = find.text('sample-shard-01');
      expect(
        tester.getCenter(name).dy,
        closeTo(tester.getCenter(find.text('已连接')).dy, 1),
      );
      if (size.width == 800) {
        expect(
          tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
          isFalse,
        );
      }
      expect(
        find.byKey(const Key('deck-card-v_lights')).hitTestable(),
        findsOneWidget,
      );
    }
    frame({
      'power': {'tractor': false},
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('sample-shard-01'), findsNothing);
    expect(find.bySemanticsLabel('牵引 · 未供电'), findsOneWidget);
    expect(find.bySemanticsLabel('护盾 · 未知'), findsOneWidget);
    expect(find.byTooltip('查看供电回路 · 1 / 8 已知'), findsOneWidget);
    frame({
      'phase': 3,
      'power': {'sensors': true, 'shield_generators': true},
    });
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('量子 · 已供电'), findsOneWidget);
    expect(find.bySemanticsLabel('雷达 · 已供电'), findsOneWidget);
    expect(find.byTooltip('查看供电回路 · 2 / 7 已知'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.pumpAndSettle();
    expect(model.station, 'perf');
    expect(model.command('v_lights', 0), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
    expect(model.station, 'perf');
  });

  testWidgets(
    '01 scales SDK metres to Km, Mm and Gm including rounded unit boundaries',
    (tester) async {
      final screen = ScreenModel()..setMotion(false);
      addTearDown(screen.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: screen, remote: true, onSettings: () {}),
        ),
      );
      for (final station in [null, 'flight']) {
        screen.select(station);
        for (final (metres, value, unit) in [
          (0, '0.0', 'Km'),
          (1000, '1.0', 'Km'),
          (1150, '1.2', 'Km'),
          (1250, '1.3', 'Km'),
          (999949, '999.9', 'Km'),
          (999950, '1.0', 'Mm'),
          (1000000, '1.0', 'Mm'),
          (7142000, '7.1', 'Mm'),
          (999949999, '999.9', 'Mm'),
          (999950000, '1.0', 'Gm'),
          (1000000000, '1.0', 'Gm'),
          (999950000000, '1000.0', 'Gm'),
          (12345000000, '12.3', 'Gm'),
        ]) {
          screen.receive(sample({'phase': 4, 'remaining': metres}));
          await tester.pump();
          expect(find.text(value), findsWidgets, reason: '$metres m');
          expect(find.text(' $unit'), findsOneWidget);
        }
        for (final absent in [null, -1, double.nan, double.infinity]) {
          expect(travelDistance(absent), ('—', ''));
          screen.receive(sample({'phase': 4, 'remaining': absent}));
          await tester.pump();
          expect(find.text('12.3'), findsNothing);
          for (final unit in ['Km', 'Mm', 'Gm']) {
            expect(find.text(' $unit'), findsNothing);
          }
        }
      }
    },
  );
  test(
    'snapshots replace rather than patch; stale and denied drop readings',
    () {
      final screen = ScreenModel();
      screen.receive(sample());
      expect(screen.frame.number('speed'), 0);
      expect(screen.frame.number('radar'), isNull);
      screen.receive(sample({'key': 'B', 'speed': null}));
      expect(screen.frame.number('speed'), isNull);
      screen.receive(sample({'seated': false}));
      expect(screen.frame.number('speed'), isNull);
      screen.receive(sample()..['status'] = 'reconnecting');
      expect(screen.frame.state, isEmpty);
      screen.receive(sample());
      screen.clear('设备已断开');
      expect(screen.frame.state, isEmpty);
      expect(screen.frame.alarms, isEmpty);
      expect(shortArc(359, 1), 2);
      expect(shortArc(1, 359), -2);
    },
  );
  test('pinning is per display and does not suppress alerts', () {
    final left = ScreenModel()..select('flight');
    final right = ScreenModel();
    final packet = sample()
      ..['view'] = 'combat'
      ..['alarms'] = ['导弹来袭'];
    for (final screen in [left, right]) {
      screen.receive(packet);
    }
    expect(right.station, 'combat');
    expect(left.station, 'flight');
    expect(left.frame.alarms, ['导弹来袭']);
    left.select(null);
    expect(left.station, 'combat');
  });
  testWidgets('drive start uses the cockpit dial before any target or ETA', (
    tester,
  ) async {
    final m = ScreenModel()..setMotion(false);
    addTearDown(m.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: m, remote: true, onSettings: () {}),
      ),
    );
    for (final pin in [null, 'flight']) {
      m.select(pin);
      m.receive(
        sample({
          'phase': 2,
          'mode': 'NAV',
          'quantumActive': true,
          'spool': 0,
          'eta': 20,
        })..['view'] = 'quantum',
      );
      await tester.pump();
      expect(m.station, pin ?? 'flight');
      expect(find.text('量子启动'), findsOneWidget);
      expect(find.text('引擎启动'), findsOneWidget);
      expect(find.text('距抵达'), findsNothing);
      expect(find.text('00:00:20'), findsNothing);
      m.receive(sample({'quantumActive': true, 'spool': 100}));
      await tester.pump();
      expect(find.text('量子启动'), findsOneWidget);
      m.receive(sample({'phase': 2, 'mode': 'SCM', 'quantumActive': false}));
      await tester.pump();
      expect(find.text('量子启动'), findsNothing);
    }
  });
  testWidgets('R5 quantum: only genuine completion shows 100%, no early ETA', (
    tester,
  ) async {
    final m = ScreenModel()..setMotion(false);
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: m, remote: true, onSettings: () {}),
      ),
    );
    for (final station in [null, 'flight']) {
      m.select(station);
      for (final (target, drive, progress, note) in [
        (99.67, 100, '99%', '引擎已就绪 · 目标校准中'),
        (100, 99.999, '99%', '目标已对准 · 引擎启动中'),
        (null, 36, '36%', '未提供目标校准进度'),
        (0, null, '0%', '未提供引擎启动进度'),
        (100, 100, '100%', '两项已就绪 · 等待游戏进入航行'),
      ]) {
        m.receive(
          sample({
            'phase': 3,
            'calibration': target,
            'spool': drive,
            'eta': 22,
          }),
        );
        await tester.pump();
        expect(
          find.text(progress),
          progress == '100%' ? findsNWidgets(2) : findsOneWidget,
        );
        expect(find.text(note), findsOneWidget);
        expect(find.text('00:00:22'), findsNothing);
      }
    }
    m.select('flight');
    m.receive(sample({'phase': 4, 'eta': 22}));
    await tester.pump();
    expect(find.text('00:00:22'), findsOneWidget);
    m.receive(sample({'phase': 5}));
    await tester.pump();
    expect(find.text('量子冷却'), findsOneWidget);
    expect(find.text('00:00:22'), findsNothing);
  });
  testWidgets(
    'R5 alarm reads only host-confirmed sink values on the current frame',
    (tester) async {
      final m = ScreenModel()
        ..setMotion(false)
        ..select('engineering');
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: m, remote: true, onSettings: () {}),
        ),
      );
      void packet(Json fields) => m.receive(
        sample({'sinkWarning': true, ...fields})
          ..['alarms'] = ['近地下降过快', '后盾过低'],
      );
      packet({'radar': 24, 'vertical': -6.2});
      await tester.pump();
      expect(find.textContaining('24 m / −6.2 m/s'), findsOneWidget);
      expect(find.textContaining('请减小下降率'), findsOneWidget);
      expect(find.textContaining('后盾过低'), findsOneWidget);
      packet({'radar': 0});
      await tester.pump();
      expect(find.textContaining('0 m / —'), findsOneWidget);
      expect(find.textContaining('6.2'), findsNothing);
      m.receive(sample({'radar': 24, 'vertical': -6.2}));
      await tester.pump();
      expect(find.textContaining('请减小下降率'), findsNothing);
    },
  );
  testWidgets(
    'R5 pinned 01 is retained until a player opens the suggested station',
    (tester) async {
      final m = ScreenModel()..setMotion(false);
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: m, remote: true, onSettings: () {}),
        ),
      );
      for (final (seat, reason, next) in [
        ({'movement': 1, 'seated': false}, '步行', 'flight'),
        ({'seated': true, 'turret': true}, '炮塔', 'combat'),
        ({'seated': true, 'role': 2}, '炮塔', 'combat'),
        ({'down': true}, '倒地', 'flight'),
      ]) {
        m.select('flight');
        m.receive(sample({'speed': 728, 'pilot': false, ...seat}));
        await tester.pump();
        expect(m.pinned, 'flight');
        if (next == 'flight') {
          expect(find.text('个人状态'), findsOneWidget);
          expect(find.byKey(const Key('flight-systems')), findsNothing);
          expect(find.byTooltip('自定义操控台'), findsNothing);
          continue;
        }
        expect(find.text('$reason · 无驾驶仪表'), findsOneWidget);
        expect(find.byKey(const Key('flight-systems')), findsNothing);
        expect(find.text('728'), findsNothing);
        await tester.tap(find.text('查看当前场景'));
        await tester.pump();
        expect(m.station, next);
      }
      m.select('flight');
      m.receive(sample({'game': 1, 'seated': false}));
      await tester.pump();
      expect(find.textContaining('主菜单'), findsWidgets);
      await tester.tap(find.text('查看性能'));
      await tester.pump();
      expect(m.station, 'perf');
      m.select('flight');
      m.receive(sample({'radar': null}));
      await tester.pump();
      expect(find.byKey(const Key('flight-systems')), findsOneWidget);
      expect(find.text('未提供'), findsOneWidget);
    },
  );
  testWidgets('center strip pairs reserve values and icon-only circuits', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = ScreenModel()
      ..setMotion(false)
      ..receive(
        sample({
          'hydrogen': 0,
          'quantum': 100,
          'boost': null,
          'power': {
            'weapons': true,
            'engines': false,
            'tractor': false,
            'shield_generators': false,
            'shield_emitters': true,
          },
        }),
      );
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: model, remote: true, onSettings: () {}),
      ),
    );
    final strip = find.byKey(const Key('flight-systems'));
    Finder within(Finder f) => find.descendant(of: strip, matching: f);
    for (final size in const [
      Size(1440, 900),
      Size(1020, 740),
      Size(800, 1280),
      Size(390, 844),
      Size(320, 568),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(within(find.byType(LinearProgressIndicator)), findsNothing);
      for (final text in ['0%', '100%', '—']) {
        expect(within(find.text(text)), findsOneWidget);
      }
      expect(find.bySemanticsLabel('加力余量 · 未知'), findsOneWidget);
      expect(within(find.text('已供电')), findsNothing);
      expect(within(find.text('未供电')), findsNothing);
      expect(within(find.byIcon(Icons.close)), findsNWidgets(2));
      expect(within(find.byIcon(Icons.contrast)), findsOneWidget);
      expect(within(find.byIcon(Icons.question_mark)), findsNWidgets(4));
      final reserve = tester.getCenter(within(find.text('100%')));
      final engine = tester.getCenter(find.bySemanticsLabel('引擎 · 未供电'));
      expect(tester.getCenter(strip).dx, closeTo(size.width / 2, 1));
      if (size.width > 680) {
        expect(engine.dy, closeTo(reserve.dy, 1));
        expect(engine.dx, greaterThan(reserve.dx));
      } else {
        expect(engine.dy, greaterThan(reserve.dy));
      }
      expect(tester.takeException(), isNull);
    }
    model.clear('断流');
    await tester.pumpAndSettle();
    expect(strip, findsNothing);
  });

  testWidgets(
    'vitals fill the flight wing without moving the center or phone layout',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final model = ScreenModel()..setMotion(false);
      addTearDown(model.dispose);
      final systems = find.byKey(const Key('flight-systems'));
      for (final size in const [
        Size(1020, 740),
        Size(1180, 820),
        Size(1440, 900),
        Size(1920, 1080),
        Size(800, 1280),
        Size(390, 844),
      ]) {
        tester.view.physicalSize = size;
        for (final phase in [1, 4]) {
          model.receive(
            sample({
              'phase': phase,
              'uec': '48650',
              'health': 97,
              'oxygen': 99,
              'food': 76,
              'water': 84,
            }),
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Panel(model: model, remote: true, onSettings: () {}),
            ),
          );
          await tester.pumpAndSettle();
          final balance = tester.getCenter(find.text('48,650 UEC'));
          final health = tester.getCenter(find.text('生命'));
          final oxygen = tester.getCenter(find.text('血氧'));
          if (size.width >= 1020) {
            expect(
              balance.dy,
              closeTo(tester.getCenter(systems).dy, 3),
              reason: '$size phase $phase',
            );
            expect(oxygen.dy - health.dy, greaterThan(36));
            expect(
              tester.getCenter(find.text('饱食度')).dy,
              greaterThan(oxygen.dy),
            );
            expect(
              tester.getCenter(find.text('水分')).dy,
              greaterThan(tester.getCenter(find.text('饱食度')).dy),
            );
            expect(find.text('48,650 UEC').hitTestable(), findsOneWidget);
          } else {
            expect(health.dy, closeTo(oxygen.dy, 1));
            if (size.width == 800) {
              final summary = find.text(phase == 4 ? '量子态 · 暂停低盾提示' : '威胁 —');
              expect(
                tester.getCenter(summary).dy - balance.dy,
                inInclusiveRange(15, 50),
              );
            }
          }
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets('flight mission uses full lines for long title and objective', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final title = '从新巴贝奇向轨道站运送医疗物资' * 4;
    final target = '前往货运中心，卸下全部货物并向调度员交付清单。' * 5;
    final model = ScreenModel()
      ..setMotion(false)
      ..receive(
        sample({
          'contract': {
            'title': title,
            'current_objective': {'text': target},
            'objectives_total': 8,
            'objectives_completed': 3,
          },
        }),
      );
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: model, remote: true, onSettings: () {}),
      ),
    );
    for (final size in [
      const Size(1440, 900),
      const Size(800, 1280),
      const Size(390, 844),
      const Size(320, 568),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      for (final text in [title, target]) {
        final line = tester.widget<Text>(find.text(text));
        expect(line.maxLines, isNull);
        expect(line.overflow, isNot(TextOverflow.ellipsis));
      }
      expect(
        tester.getSize(find.text(target)).width,
        greaterThanOrEqualTo(tester.getSize(find.text(title)).width),
      );
      expect(find.text('已完成 3 / 8'), findsOneWidget);
      expect(find.text('无时限'), findsOneWidget);
      if (size.width < 680) {
        expect(
          tester.getTopLeft(find.text('追踪任务')).dy,
          lessThan(tester.getTopLeft(find.text('个人状态')).dy),
        );
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'large text moves the deadline below its label instead of shrinking it',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final model = ScreenModel()
        ..setMotion(false)
        ..receive(
          sample({
            'contract': {'title': '物资交付', 'ends_at_unix_ms': 1767234567000},
          }),
        );
      addTearDown(model.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: model, remote: true, onSettings: () {}),
        ),
      );
      final date = find.text(localStamp(1767234567000, date: true));
      expect(
        tester.getTopLeft(date).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.text(' 本地截止')).dy),
      );
    },
  );

  testWidgets(
    'R5: 01 keeps both wings, replacing the entire flight core for quantum',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
      final model = ScreenModel()
        ..setMotion(false)
        ..receive(sample({'radar': 1240, 'speed': 286, 'heading': 247}));
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: model, remote: true, onSettings: () {}),
        ),
      );
      expect(find.text('已连接'), findsOneWidget);
      final left = tester.getTopLeft(find.text('个人状态'));
      final right = tester.getTopLeft(find.text('追踪任务'));
      final systems = find.byKey(const Key('flight-systems'));
      final stripCenter = tester.getCenter(systems);
      expect(stripCenter.dx, 720);
      expect(left.dx, closeTo(77, 5));
      expect(right.dx, closeTo(1157, 6));
      expect(tester.getCenter(find.text('247°')).dx, 720);
      expect(tester.getCenter(find.text('286')).dx, closeTo(408, 5));
      expect(tester.getCenter(find.text('1240')).dx, closeTo(1032, 5));
      for (final phase in [3, 4]) {
        model.receive(
          sample({
            'phase': phase,
            'radar': 1240,
            'speed': 286,
            'heading': 247,
            'eta': 108,
            'calibration': 54,
            'spool': 85,
          })..['view'] = 'quantum',
        );
        await tester.pump();
        expect(find.text('286'), findsNothing);
        expect(find.text('1240'), findsNothing);
        expect(find.text('247°'), findsNothing);
        expect(find.text('垂直速度'), findsNothing);
        expect(find.text(phase == 3 ? '量子对准' : '距抵达'), findsOneWidget);
        expect(tester.getTopLeft(find.text('个人状态')), left);
        expect(tester.getTopLeft(find.text('追踪任务')), right);
        expect(tester.getCenter(systems), stripCenter);
      }
      model.receive(
        sample({
          'approach': true,
          'gear': 3,
          'landed': false,
          'sinkWarning': true,
        }),
      );
      await tester.pump();
      expect(find.textContaining('未接地'), findsOneWidget);
      await tester.tap(find.text('查看护盾'));
      await tester.pump();
      expect(find.text('返回进近'), findsOneWidget);
      model.receive(sample({'approach': true, 'key': 'another'}));
      await tester.pump();
      expect(find.text('查看护盾'), findsOneWidget);
    },
  );
  for (final size in [
    const Size(1440, 900),
    const Size(1280, 800),
    const Size(800, 1280),
    const Size(390, 844),
    const Size(320, 568),
  ]) {
    testWidgets('shared cockpit · $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final model = ScreenModel()
        ..receive(
          sample({
            'radar': 1234,
            'crime': 0,
            'uec': '9007199254740993',
            'heading': 360,
            'contract': {'title': '运输任务' * 50},
          }),
        );
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: model, remote: true, onSettings: () {}),
        ),
      );
      expect(find.text('000°'), findsOneWidget);
      expect(find.text('1234'), findsOneWidget);
      expect(find.text('未共享'), findsNothing);
      expect(find.text('9,007,199,254,740,993 UEC'), findsOneWidget);
      expect(tester.takeException(), isNull);
      model.receive(sample({'phase': 3, 'spool': 0}));
      await tester.pump();
      expect(find.text('1234'), findsNothing);
      expect(find.text('目标校准'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      model.receive(sample({'approach': true, 'vertical': -2.1}));
      await tester.pump();
      expect(find.text('进近辅助'), findsOneWidget);
      expect(tester.takeException(), isNull);
      model.clear('设备已断开');
      await tester.pump();
      expect(find.text('VEGA MOCK'), findsNothing);
      expect(find.text('进近辅助'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
