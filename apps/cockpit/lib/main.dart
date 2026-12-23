import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'panel.dart';
import 'remote.dart';
import 'settings.dart';
import 'skyline.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MainApp());
}

class MainApp extends StatefulWidget {
  const MainApp({super.key, this.session});
  final Session? session;
  @override
  State<MainApp> createState() => _AppState();
}

class _AppState extends State<MainApp> {
  late final session = widget.session ?? Session();
  late final AppLifecycleListener lifecycle;
  bool settings = false;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onHide: () => session.visibility(false),
      onShow: () => session.visibility(true),
    );
    unawaited(session.run(session.startup));
  }

  @override
  void dispose() {
    lifecycle.dispose();
    session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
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
              close: () => setState(() => settings = false),
            ),
        ],
      ),
    ),
  );
}
