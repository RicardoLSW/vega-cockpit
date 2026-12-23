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
