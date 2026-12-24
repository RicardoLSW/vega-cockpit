import 'dart:async';

import 'package:cockpit/main.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';

import 'archive_test.dart' show data;
import 'stations_test.dart' show packet;

// No sockets: a resume must wait for a fresh host grant and new telemetry.
class _Screen extends Remote {
  _Screen(Session link)
    : super(Uri.https('127.0.0.1:39421'), [], link.screen, () {});
  int reads = 0;
  @override
  void resume() => reads++;
}

class _Mobile extends Session {
  @override
  bool get desktop => false;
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
    'pair locally: explain iOS permission without asking for game credentials',
    (tester) async {
      await tester.pumpWidget(MainApp(session: _Mobile()));
      await tester.pumpAndSettle();
      expect(find.textContaining('本地网络'), findsWidgets);
      expect(find.textContaining('开火与失速振动'), findsOneWidget);
      expect(find.text('连接游戏'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    },
    variant: ios,
  );

  testWidgets(
    'inactive locks 07 and 09 immediately; no stale reply or replay on resume',
    (tester) async {
      final change = tester.binding.handleAppLifecycleStateChanged;
      change(AppLifecycleState.resumed);
      final link = _Mobile();
      final remote = _Screen(link)..approved = true;
      link.remote = remote;
      final reply = Completer<Json>();
      var calls = 0;
      final m = link.screen
        ..setMotion(false)
        ..select('deck')
        ..setHistory('manage')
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
      expect(m.history, 'unavailable');
      expect(m.pending, isFalse);
      change(AppLifecycleState.hidden);
      change(AppLifecycleState.paused);
      reply.complete({'status': 1});
      await pending;
      change(AppLifecycleState.hidden);
      change(AppLifecycleState.inactive);
      expect(remote.reads, 0);
      change(AppLifecycleState.resumed);
      expect(remote.reads, 1);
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
      'nine stations and settings respect insets and large type: $size',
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
        link.remote = _Screen(link)..approved = true;
        final m = link.screen
          ..setMotion(false)
          ..receive(_frame())
          ..select('flight')
          ..setHistory('manage')
          ..archive = (_) async => {
            ...data,
            'connected': true,
            'ids': <int>[],
            'total': 0,
            'recording': false,
          };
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
        await tester.ensureVisible(find.text('冻结回放'));
        await tester.tap(find.text('冻结回放'));
        await tester.pumpAndSettle();
        expect(find.text('返回实时').hitTestable(), findsOneWidget);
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
