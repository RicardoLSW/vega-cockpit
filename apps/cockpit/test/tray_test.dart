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
  Future<void> quit() async {}
  final devices = [
    for (final id in ['a', 'b'])
      {
        'id': id,
        'label': '设备 $id',
        'approved': true,
        'online': true,
        'proof': 'sample',
        'history': id == 'a' ? 'requested' : 'locked',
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
    if (op == 'devices' && args['action'].toString().startsWith('history_')) {
      devices.singleWhere(
        (d) => d['id'] == args['device'],
      )['history'] = switch (args['action']) {
        'history_view' => 'view',
        'history_manage' => 'manage',
        _ => 'locked',
      };
    }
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
      Future<void> choose(String label) async {
        final button = find.text(label).first;
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      expect(find.textContaining('申请查看历史'), findsOneWidget);
      await choose('仅允许查看历史');
      expect(host.devices.first['history'], 'view');
      await choose('允许查看与管理');
      await choose('取消');
      expect(host.devices.first['history'], 'view');
      await choose('允许查看与管理');
      await choose('允许管理');
      expect(host.devices.first['history'], 'manage');
      expect(host.devices.last['history'], 'locked');
      await choose('撤销历史');
      expect(host.devices.first['history'], 'locked');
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
