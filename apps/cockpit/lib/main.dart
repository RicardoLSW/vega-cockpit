import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'panel.dart';
import 'remote.dart';
import 'settings.dart';
import 'skyline.dart';
import 'update/sheet.dart';
import 'update/native_update.dart' as updates;

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  if (!updates.startHelper(args)) runApp(MainApp(args: args));
}

class MainApp extends StatefulWidget {
  const MainApp({
    super.key,
    this.session,
    this.args = const [],
    this.updateJob,
  });
  final updates.UpdateJob? updateJob;
  final List<String> args;
  final Session? session;
  @override
  State<MainApp> createState() => _AppState();
}

class _AppState extends State<MainApp> {
  late final session = widget.session ?? Session();
  late final AppLifecycleListener lifecycle;
  bool settings = false;
  final navigator = GlobalKey<NavigatorState>();
  final messenger = GlobalKey<ScaffoldMessengerState>();
  updates.UpdateJob? job;
  late final Future<void> initialized = _loadUpdater();
  bool showingUpdates = false, pendingStartup = false;

  Future<void> _loadUpdater() async {
    if (widget.updateJob == null && !updates.target.automatic) return;
    final updater =
        widget.updateJob ??
        updates.UpdateJob(
          session,
          await rootBundle.loadString('assets/version.txt'),
        );
    if (!mounted) return;
    job = updater;
    await updater.loadPreference();
  }

  Future<void> openUpdates() async {
    if (showingUpdates) return;
    showingUpdates = true;
    try {
      await initialized;
      final overlay = navigator.currentState?.overlay?.context;
      if (overlay == null || !overlay.mounted) return;
      await showUpdates(overlay, session, controller: job);
    } finally {
      showingUpdates = false;
      unawaited(_tryStartup());
    }
  }

  Future<bool> confirmTray() async {
    final context = navigator.currentState?.overlay?.context;
    if (context == null) return false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('收起到系统托盘'),
            content: const Text(
              '最小化或点 × 只收起窗口，遥测继续更新。点击通知区的 VEGA 恢复座舱，右键可彻底退出。',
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

  @override
  void initState() {
    super.initState();
    session.screen.confirmTray = confirmTray;
    // On iOS the switcher and Control Center can leave a scene inactive
    // without hiding it. Do not resume on the intermediate hidden → inactive.
    lifecycle = session.appleMobile
        ? AppLifecycleListener(
            onStateChange: (state) =>
                session.visibility(state == AppLifecycleState.resumed),
          )
        : AppLifecycleListener(
            onHide: () {
              if (!session.desktop) job?.stopStartup();
              session.visibility(false);
            },
            onShow: () {
              session.visibility(true);
              unawaited(_tryStartup());
            },
          );
    session.afterUpdate = updates.isTrial(widget.args);
    unawaited(_start());
  }

  Future<void> _start() async {
    await session.run(session.startup);
    if (!mounted) return;
    final result = await updates.afterBoot(widget.args, session);
    if (!mounted) return;
    final overlay = navigator.currentState?.overlay?.context;
    if (result != null || session.afterUpdate) {
      if (result != null && overlay != null && overlay.mounted) {
        await showUpdates(overlay, session, initial: result);
      }
      return;
    }
    await initialized;
    pendingStartup = true;
    await _tryStartup();
  }

  Future<void> _tryStartup() async {
    final updater = job;
    if (!mounted ||
        !pendingStartup ||
        updater == null ||
        !session.visible ||
        showingUpdates) {
      return;
    }
    pendingStartup = false;
    await updater.onStartup();
    final ready = updater.ready;
    if (!mounted || showingUpdates || ready == null) return;
    // Do not interrupt the cockpit or take focus from the connection form.
    messenger.currentState?.showSnackBar(
      SnackBar(
        content: Text('VEGA v${ready.version} 已下载并校验，等待确认安装。'),
        duration: const Duration(seconds: 12),
        action: SnackBarAction(label: '查看更新', onPressed: openUpdates),
      ),
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    job?.dispose();
    session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    scaffoldMessengerKey: messenger,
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
              session: session,
              onUpdates: openUpdates,
              close: () => setState(() => settings = false),
            ),
        ],
      ),
    ),
  );
}
