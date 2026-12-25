import 'dart:async';

import 'package:cockpit/main.dart';
import 'package:cockpit/direct.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';

import 'stations_test.dart' show packet;

class _Mobile extends Session {
  @override
  bool get desktop => false;
  @override
  Future<void> startup([LocalHost? pipe]) async {
    if (!active) await super.startup(pipe);
  }
}

Json _frame() => packet(1, {'pilot': true, 'speed': 286})
  ..['deck'] = {
    'epoch': 1,
    'state': 'ready',
    'ticket': 'synthetic',
    'actions': [
      {
        'action_name': 'v_lights',
        'category': 'lights_controller',
        'holdable': false,
      },
    ],
  };

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  testWidgets(
    'iOS describes local permission and accepts direct game credentials',
    (tester) async {
      await tester.pumpWidget(MainApp(session: _Mobile()));
      await tester.pumpAndSettle();
      expect(find.textContaining('本地网络'), findsWidgets);
      expect(find.textContaining('开火与失速振动'), findsOneWidget);
      expect(find.text('游戏电脑 IPv4'), findsOneWidget);
      expect(find.text('记住遥测口令，下次自动连接'), findsOneWidget);
    },
    variant: ios,
  );

  testWidgets(
    'inactive locks the dock immediately; no stale reply or replay on resume',
    (tester) async {
      final change = tester.binding.handleAppLifecycleStateChanged;
      change(AppLifecycleState.resumed);
      final link = _Mobile();
      int reads = 0;
      link.active = true;
      link.host = DirectHost(
        transport: (command) async {
          if (command['op'] == 'read') {
            reads++;
            return Completer<Json>().future;
          }
          return {};
        },
      );
      final reply = Completer<Json>();
      var calls = 0;
      final m = link.screen
        ..setMotion(false)
        ..select('flight')
        ..receive(_frame())
        ..sendAction = (_) {
          calls++;
          return reply.future;
        };
      await tester.pumpWidget(MainApp(session: link));
      final pending = m.trigger('v_lights', 0, m.deckRevision);
      expect(m.pending, isTrue);
      change(AppLifecycleState.inactive);
      expect(m.frame.state, isEmpty);
      expect(m.actions, isEmpty);
      expect(m.pending, isFalse);
      change(AppLifecycleState.hidden);
      change(AppLifecycleState.paused);
      reply.complete({'status': 1});
      await pending;
      change(AppLifecycleState.hidden);
      change(AppLifecycleState.inactive);
      await tester.pump();
      expect(reads, 0);
      change(AppLifecycleState.resumed);
      await tester.pump();
      expect(reads, 1);
      expect(m.receipt, isEmpty);
      expect(m.command('v_lights', 0), isNull);
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox());
    },
    variant: ios,
  );

  for (final size in const [
    Size(393, 852),
    Size(507, 694),
    Size(852, 393),
    Size(820, 1180),
    Size(1180, 820),
    Size(320, 720),
  ]) {
    testWidgets(
      'four stations and settings respect insets and large type: $size',
      (tester) async {
        final insets = size.height == 393
            ? const FakeViewPadding(left: 59, right: 59, bottom: 21)
            : size.width == 393
            ? const FakeViewPadding(top: 59, bottom: 34)
            : const FakeViewPadding(top: 24, bottom: 20);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size
          ..viewPadding = insets
          ..padding = insets;
        addTearDown(tester.view.reset);
        final scale = size.width == 507 || size.width == 320 ? 3.1 : 2.0;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final link = _Mobile();
        link.active = true;
        final m = link.screen
          ..setMotion(false)
          ..receive(_frame())
          ..select('flight');
        m.sendAction = (_) => fail('navigation must never send a command');
        await tester.pumpWidget(MainApp(session: link));
        for (final entry in stations.entries) {
          final nav = find.text(entry.value).last;
          final center = tester.getCenter(nav);
          expect(center.dy, lessThan(size.height - insets.bottom));
          expect(
            center.dx,
            inInclusiveRange(insets.left, size.width - insets.right),
          );
          await tester.tap(nav);
          await tester.pumpAndSettle();
          expect(m.station, entry.key);
          if (entry.key == 'flight') {
            m.receive(packet(2, {'phase': null, 'pilot': true, 'speed': 286}));
            await tester.pumpAndSettle();
            m.receive(_frame());
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull, reason: entry.key);
        }
        expect(find.text('黑匣子'), findsNothing);
        await tester.tap(find.text('已连接').first);
        await tester.pumpAndSettle();
        expect(find.text('本屏 · 连接设置'), findsOneWidget);
        expect(
          MediaQuery.textScalerOf(tester.element(find.text('本屏 · 连接设置')))
              .scale(14),
          closeTo(14 * scale, 0.01),
        );
        await tester.pumpWidget(const SizedBox());
      },
      variant: ios,
    );
  }
}
