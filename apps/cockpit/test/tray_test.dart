import 'dart:async';

import 'package:cockpit/main.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/native.dart';
import 'package:cockpit/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tray_manager/tray_manager.dart' as tray;
import 'package:window_manager/window_manager.dart';

class _Window implements WindowManager {
  final calls = <Symbol>[];
  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName);
    return Future<void>.value();
  }

  int count(Symbol action) => calls.where((c) => c == action).length;
}

class _Icon implements tray.TrayManager {
  bool available = true;
  final listeners = <tray.TrayListener>[];
  @override
  void addListener(tray.TrayListener listener) => listeners.add(listener);
  @override
  void removeListener(tray.TrayListener listener) => listeners.remove(listener);
  void dispatch(tray.MenuItem item) {
    // tray_manager 0.5.2 walks the actual observer list, not a copy.
    for (final listener in listeners) {
      listener.onTrayMenuItemClick(item);
    }
  }

  Completer<void>? pendingDestroy;
  int destroys = 0;
  @override
  Future<void> destroy() async {
    destroys++;
    await pendingDestroy?.future;
  }

  late tray.Menu menu;
  @override
  Future<void> setContextMenu(tray.Menu value) async {
    menu = value;
  }

  @override
  Future<Rect?> getBounds() async =>
      available ? const Rect.fromLTWH(5, 5, 16, 16) : null;
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Host implements LocalHost {
  @override
  void Function()? stopped;
  @override
  void summary(String text) {}
  @override
  Future<void> quit() async {
    quits++;
    await pendingQuit?.future;
  }

  int quits = 0;
  Completer<void>? pendingQuit;
  final devices = [
    for (final id in ['a', 'b'])
      {
        'id': id,
        'label': '设备 $id',
        'approved': true,
        'online': true,
        'proof': 'sample',
        'manual': true,
      },
  ];
  Json get report => {
    'devices': devices,
    'id': 'host',
    'origin': 'https://127.0.0.1:4040',
    'fingerprint': 'synthetic',
  };
  @override
  Future<dynamic> request(String op, [Json args = const {}]) async {
    if (op == 'devices' && args['action'] == 'remove') {
      devices.removeWhere((d) => d['id'] == args['device']);
    }
    return report;
  }
}

class _Session extends Session {
  @override
  Future<void> startup([LocalHost? pipe]) async {}
}

void main() {
  testWidgets(
    'exit freezes tray input before the pipe drains and posts one real close',
    (tester) async {
      final host = _Host()..pendingQuit = Completer<void>();
      final win = _Window();
      final icon = _Icon()..pendingDestroy = Completer<void>();
      final screen = ScreenModel();
      addTearDown(screen.dispose);
      final ctrl = DesktopTray(host, screen, window: win, tray: icon);
      await ctrl.install();
      final exit = icon.menu.items!.firstWhere((i) => i.key == 'exit');
      icon.dispatch(exit);
      icon.dispatch(exit);
      ctrl.onWindowClose();
      ctrl.onTrayIconMouseDown();
      await tester.pump();
      expect(ctrl.closing, isTrue);
      expect(host.quits, 1);
      expect(win.count(#show), 0);
      expect(win.count(#close), 0);
      host.pendingQuit!.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(icon.destroys, 1);
      expect(
        win.calls,
        containsAllInOrder([#removeListener, #setPreventClose, #close]),
      );
      expect(win.count(#close), 1);
      expect(win.count(#destroy), 0);
      icon.pendingDestroy!.complete();
      await ctrl.dispose();
      expect(win.count(#close), 1);
    },
  );
  testWidgets(
    'first collapse, cancel, minimize, close, restore and per-device removal',
    (tester) async {
      final host = _Host(), win = _Window(), icon = _Icon();
      final session = _Session()
        ..host = host
        ..active = true
        ..sharing = host.report;
      session.screen
        ..setMotion(false)
        ..receive({
          'status': 'connected',
          'state': {'seated': true, 'pilot': true},
        })
        ..select('flight');
      await tester.pumpWidget(MainApp(session: session));
      await tester.pumpAndSettle();
      final ctrl = DesktopTray(host, session.screen, window: win, tray: icon);
      await ctrl.install();
      ctrl.onWindowClose();
      await tester.pumpAndSettle();
      expect(find.text('收起到系统托盘'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(win.count(#hide), 0);
      ctrl.onWindowMinimize();
      await tester.pumpAndSettle();
      expect(win.count(#restore), 1);
      await tester.tap(find.text('收起到托盘'));
      await tester.pumpAndSettle();
      expect(win.count(#hide), 1);
      ctrl.onTrayMenuItemClick(
        icon.menu.items!.firstWhere((i) => i.key == 'show'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Windows · 设备管理'), findsNothing);
      ctrl.onWindowClose();
      await tester.pumpAndSettle();
      expect(win.count(#hide), 2);
      ctrl.onTrayMenuItemClick(
        icon.menu.items!.firstWhere((i) => i.key == 'devices'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Windows · 设备管理'), findsOneWidget);
      expect(find.text('断开设备'), findsNWidgets(2));
      expect(find.textContaining('申请查看历史'), findsNothing);
      expect(find.text('仅允许查看历史'), findsNothing);
      expect(find.text('允许查看与管理'), findsNothing);
      await tester.ensureVisible(find.text('断开设备').first);
      await tester.tap(find.text('断开设备').first);
      await tester.pumpAndSettle();
      expect(host.devices.single['id'], 'b');
      expect(session.screen.pinned, 'flight');
      icon.available = false;
      ctrl.onWindowClose();
      await tester.pumpAndSettle();
      ctrl.onWindowMinimize();
      await tester.pumpAndSettle();
      expect(win.count(#minimize), 1);
      expect(win.count(#hide), 2);
      await ctrl.dispose();
      await tester.pumpWidget(const SizedBox());
    },
  );
}
