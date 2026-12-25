import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'panel.dart';
import 'remote.dart';
import 'settings.dart';
import 'skyline.dart';
import 'update/sheet.dart';
import 'update/web_update.dart'
    if (dart.library.io) 'update/native_update.dart'
    as updates;

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  if (!updates.startHelper(args)) runApp(MainApp(args: args));
}

class MainApp extends StatefulWidget {
  const MainApp({super.key, this.session, this.args = const []});
  final List<String> args;
  final Session? session;
  @override
  State<MainApp> createState() => _AppState();
}

class _AppState extends State<MainApp> {
  late final session = widget.session ?? Session();
  late final AppLifecycleListener lifecycle;
  bool settings = false;
  int deviceVisit = 0;
  final navigator = GlobalKey<NavigatorState>();

  Future<bool> confirmTray() async {
    final context = navigator.currentState?.overlay?.context;
    if (context == null) return false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('收起到系统托盘'),
            content: const Text(
              '最小化或点 × 只收起窗口，采集和已连接设备不受影响。点击通知区的 VEGA 恢复座舱，右键可管理已连接设备、停止共享或彻底退出。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('收起到托盘'),
              ),
            ],
          ),
        ) ??
        false;
  }

  void openDevices() {
    if (!mounted) return;
    navigator.currentState?.popUntil((route) => route.isFirst);
    // Start at the device list, even if another sheet was previously open.
    setState(() {
      settings = true;
      deviceVisit++;
    });
    if (session.sharing != null) {
      unawaited(session.run(() => session.manage('details')));
    }
  }

  @override
  void initState() {
    super.initState();
    session.screen
      ..confirmTray = confirmTray
      ..openDevices = openDevices;
    // On iOS the switcher and Control Center can leave a scene inactive
    // without hiding it. Do not resume on the intermediate hidden → inactive.
    lifecycle = session.appleMobile
        ? AppLifecycleListener(
            onStateChange: (state) =>
                session.visibility(state == AppLifecycleState.resumed),
          )
        : AppLifecycleListener(
            onHide: () => session.visibility(false),
            onShow: () => session.visibility(true),
          );
    session.afterUpdate = updates.isTrial(widget.args);
    unawaited(_start());
  }

  Future<void> _start() async {
    await session.run(session.startup);
    if (!mounted) return;
    final result = await updates.afterBoot(widget.args, session);
    final overlay = navigator.currentState?.overlay?.context;
    if (result != null && overlay != null && overlay.mounted) {
      await showUpdates(overlay, session, initial: result);
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    title: 'VEGA · 多屏座舱',
    debugShowCheckedModeBanner: false,
    theme: cockpitTheme(),
    home: ListenableBuilder(
      listenable: session,
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [
          if (session.connected)
            ExcludeSemantics(
              excluding: settings,
              child: ExcludeFocus(
                excluding: settings,
                child: TickerMode(
                  enabled: !settings,
                  child: Panel(
                    model: session.screen,
                    remote: !session.desktop,
                    onSettings: () => setState(() => settings = true),
                    window: settings ? null : session.screen.window,
                  ),
                ),
              ),
            ),
          if (settings || !session.connected)
            Settings(
              key: ValueKey(deviceVisit),
              session: session,
              close: () => setState(() => settings = false),
            ),
        ],
      ),
    ),
  );
}
