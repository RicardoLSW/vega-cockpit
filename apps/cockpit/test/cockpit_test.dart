import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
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
      final left = tester.getTopLeft(find.text('推进储备'));
      final right = tester.getTopLeft(find.text('个人状态'));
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
        expect(tester.getTopLeft(find.text('推进储备')), left);
        expect(tester.getTopLeft(find.text('个人状态')), right);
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
  testWidgets(
    'R5 strip editing is local, bounded, and never sends a game action',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final left = ScreenModel()
        ..setMotion(false)
        ..receive(sample());
      final other = ScreenModel();
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: left, remote: false, onSettings: () {}),
        ),
      );
      await tester.tap(find.byTooltip('自定义状态栏'));
      await tester.pumpAndSettle();
      final limit = find.widgetWithText(FilterChip, '速度限制');
      expect(tester.widget<FilterChip>(limit).onSelected, isNull);
      await tester.tap(find.widgetWithText(FilterChip, '起落架'));
      await tester.pumpAndSettle();
      await tester.tap(limit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存布局'));
      await tester.pumpAndSettle();
      expect(left.slots.last, 'limit');
      expect(left.slots, hasLength(8));
      expect(other.slots.first, 'gear');
      expect(find.text('速度限制'), findsOneWidget);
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
      expect(find.text('未共享'), findsNWidgets(2));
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
