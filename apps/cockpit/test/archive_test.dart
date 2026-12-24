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
