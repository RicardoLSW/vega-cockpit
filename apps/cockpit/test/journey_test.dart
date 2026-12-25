import 'dart:async';

import 'package:cockpit/main.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:cockpit/remote.dart';
import 'package:cockpit/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';

class Peripheral extends Session {
  @override
  bool get desktop => false;
}

class FakeHost implements LocalHost {
  @override
  void Function()? stopped;
  @override
  Future<void> quit() async {}
  @override
  void summary(String text) {}
  final calls = <String>[];
  bool restore = false, capable = true;
  String? decision;
  @override
  Future<dynamic> request(String op, [Json args = const {}]) async {
    if (op == 'devices' && args['action'] == 'details') return request('share');
    calls.add(op);
    if (op == 'devices') decision = args['action'];
    return switch (op) {
      'hello' => {'version': 3, 'vault': true, if (restore) 'port': 2942},
      'addresses' => ['192.168.0.2'],
      'share' => {
        'id': 'mock',
        'origin': 'https://127.0.0.1:45454',
        'fingerprint': 'synthetic',
        'invite': {'code': 'synthetic'},
        'devices': [
          {
            'label': '平板',
            'proof': 'synthetic',
            'approved': false,
            'id': 'one',
            'capable': capable,
          },
        ],
      },
      'read' => Completer<Json>().future,
      _ => null,
    };
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });
  testWidgets(
    'mobile directly accepts a game endpoint and optional secure restore',
    (tester) async {
      await tester.pumpWidget(MainApp(session: Peripheral()));
      await tester.pumpAndSettle();
      expect(find.text('游戏电脑 IPv4'), findsOneWidget);
      expect(find.text('2942'), findsOneWidget);
      expect(find.text('导入电脑连接文件'), findsNothing);
      expect(find.text('记住遥测口令，下次自动连接'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isTrue,
      );
      expect(find.widgetWithText(FilledButton, '连接游戏'), findsOneWidget);
      final motion = find.byKey(const ValueKey('instrument-motion'));
      await tester.ensureVisible(motion);
      await tester.tap(motion);
      await tester.pump();
      expect(tester.widget<Switch>(motion).value, isFalse);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('restored PC explains manual connection before inviting', (
    tester,
  ) async {
    final pipe = FakeHost()..restore = true;
    final link = Session();
    await link.startup(pipe);
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: link,
          builder: (_, _) => Settings(session: link, close: () {}),
        ),
      ),
    );
    expect(find.textContaining('请先主动连接游戏'), findsOneWidget);
    expect(find.text('开启共享并生成邀请'), findsNothing);
    expect(pipe.calls, isNot(contains('share')));
    await tester.tap(find.text('主动连接游戏'));
    await tester.pumpAndSettle();
    expect(pipe.calls, contains('saved'));
    expect(find.text('开启共享并生成邀请'), findsOneWidget);
    expect(pipe.calls, isNot(contains('share')));
    await tester.pumpWidget(const SizedBox());
    link.dispose();
  });
  testWidgets('compact desktop settings retain both window controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final link = Session()
      ..host = FakeHost()
      ..active = true;
    final calls = <String>[];
    link.screen.window = (
      drag: () {},
      minimize: () => calls.add('min'),
      close: () => calls.add('close'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Settings(session: link, close: () {}),
      ),
    );
    await tester.tap(find.byTooltip('最小化'));
    await tester.tap(find.byTooltip('关闭至托盘'));
    expect(calls, ['min', 'close']);
    await tester.pumpWidget(const SizedBox());
    link.dispose();
  });
  testWidgets(
    'host validates port, only shares on explicit confirmation and supports forget',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final pipe = FakeHost();
      final link = Session();
      await link.run(() => link.startup(pipe));
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: link,
            builder: (_, child) => Settings(session: link, close: () {}),
          ),
        ),
      );
      Future<void> tap(String text) async {
        final button = text == '连接游戏'
            ? find.widgetWithText(FilledButton, text)
            : find.text(text);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byType(TextField).first, '0');
      await tap('连接游戏');
      expect(pipe.calls, ['hello']);
      expect(find.textContaining('端口须'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '12345');
      await tap('记住本机口令，下次只读连接');
      await tap('连接游戏');
      expect(pipe.calls, contains('connect'));
      await tap('查找私网地址');
      expect(pipe.calls, isNot(contains('share')));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tap('开启共享并生成邀请');
      expect(pipe.calls, contains('share'));
      expect(find.textContaining('/v3/'), findsOneWidget);
      expect(find.textContaining('平板'), findsWidgets);
      expect(pipe.calls, isNot(contains('devices')));
      expect(find.textContaining('可查看个人数据并手动操控'), findsOneWidget);
      expect(find.textContaining('黑匣子'), findsNothing);
      await tap('确认配对');
      expect(pipe.decision, 'grant');
      pipe.capable = false;
      await link.run(() => link.share('127.0.0.1'));
      await tester.pumpAndSettle();
      expect(find.text('确认配对'), findsNothing);
      await tap('仅连接查看');
      expect(pipe.decision, 'approve');
      await tap('断开游戏并停止共享');
      await tap('忘记本机口令');
      expect(pipe.calls.last, 'forget');
      await tester.pumpWidget(const SizedBox());
      link.dispose();
    },
  );
  testWidgets(
    'navigation, live warnings, independent halves, ship change and travel',
    (tester) async {
      final screen = ScreenModel();
      void send(int phase, {String key = 'A', double? calibration}) =>
          screen.receive({
            'status': 'connected',
            'view': 'flight',
            'alarms': ['合成告警'],
            'state': {
              'seated': true,
              'key': key,
              'speed': key == 'A' ? 777 : 0,
              'phase': phase,
              'spool': 100,
              'calibration': calibration,
              'eta': 61,
              'faces': [
                {'name': '全向', 'value': 92},
              ],
              'power': {'engines': false},
              'uec': '9007199254740993',
              'crime': 0,
            },
          });
      send(1);
      await tester.pumpWidget(
        MaterialApp(
          home: Panel(model: screen, remote: false, onSettings: () {}),
        ),
      );
      expect(find.text('9,007,199,254,740,993 UEC'), findsOneWidget);
      expect(find.text('777'), findsOneWidget);
      send(3, key: 'B', calibration: 100);
      await tester.pump();
      expect(find.text('777'), findsNothing);
      expect(find.text('两项已就绪 · 等待游戏进入航行'), findsOneWidget);
      send(3, key: 'B');
      await tester.pump();
      expect(find.text('两项已就绪 · 等待游戏进入航行'), findsNothing);
      send(4);
      await tester.pump();
      expect(find.text('00:01:01'), findsOneWidget);
      for (final id in stations.keys) {
        await tester.tap(find.text(stations[id]!).last);
        await tester.pumpAndSettle();
        expect(screen.pinned, id);
        expect(find.text('合成告警'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.text('已固定'));
      await tester.pump();
      expect(screen.pinned, isNull);
      expect(clock(-5), '—');
    },
  );
}
