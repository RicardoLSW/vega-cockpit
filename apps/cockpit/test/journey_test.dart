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
  Future<void> quit() async {}
  @override
  void summary(String text) {}
  final calls = <String>[];
  bool restore = false;
  @override
  Future<dynamic> request(String op, [Json args = const {}]) async {
    calls.add(op);
    return switch (op) {
      'hello' => {'version': 3, 'vault': true, if (restore) 'port': 2942},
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
  testWidgets('a remote connection failure explains what to check on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = ScreenModel()..setMotion(false);
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Panel(model: model, remote: true, onSettings: () {}),
      ),
    );
    for (final (detail, title, hint) in [
      ('refused', '拒绝连接', 'External'),
      ('timeout', '连接超时', '防火墙'),
      ('permission', '网络访问受限', '本地网络'),
      ('unreachable', '无法连接游戏电脑', 'IPv4'),
      ('unavailable', '遥测服务暂不可用', 'Game Telemetry'),
      ('first_frame_timeout', '首帧超时', '主菜单'),
      ('waiting_frame', '等待首帧', '主菜单'),
    ]) {
      model.receive({
        'status': detail == 'waiting_frame' ? 'connecting' : 'disconnected',
        'linkDetail': detail,
      });
      await tester.pump();
      expect(find.textContaining(title), findsOneWidget);
      expect(find.textContaining(hint), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    model.receive({'status': 'disconnected', 'linkDetail': 'untrusted'});
    await tester.pump();
    expect(find.textContaining('untrusted'), findsNothing);
    expect(find.textContaining('连接中断'), findsOneWidget);
  });
  testWidgets('connection settings replace the retry hint on recovery', (
    tester,
  ) async {
    final session = Peripheral()..active = true;
    addTearDown(session.dispose);
    session.screen.receive({'status': 'disconnected', 'linkDetail': 'refused'});
    await tester.pumpWidget(
      MaterialApp(
        home: Settings(session: session, close: () {}),
      ),
    );
    expect(find.textContaining('拒绝连接'), findsOneWidget);
    expect(find.textContaining('External'), findsOneWidget);
    session.screen.receive({
      'status': 'connected',
      'state': {'time': 1},
    });
    await tester.pump();
    expect(find.textContaining('External'), findsNothing);
    expect(find.textContaining('游戏已直连'), findsOneWidget);
  });
  testWidgets('restored PC connects without extra authorization or sharing', (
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
    expect(link.active, isTrue);
    expect(find.textContaining('只读'), findsNothing);
    expect(find.textContaining('共享'), findsNothing);
    expect(pipe.calls, ['hello', 'read']);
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
    'desktop validates port, supports forget and never offers sharing',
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
      await tap('记住遥测口令，下次自动连接');
      await tap('连接游戏');
      expect(pipe.calls, contains('connect'));
      expect(find.textContaining('共享'), findsNothing);
      expect(find.textContaining('配对'), findsNothing);
      await tap('断开游戏');
      await tap('忘记遥测口令');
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
