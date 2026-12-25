import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'model.dart';

bool get desktop => Platform.isWindows;

const _vault = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.unlocked_this_device,
  ),
);
const _connectionKey = 'vega.display.v1';
Future<String?> readConnection() => _vault.read(key: _connectionKey);
Future<void> writeConnection(String? value) => value == null
    ? _vault.delete(key: _connectionKey)
    : _vault.write(key: _connectionKey, value: value);

const _alerts = MethodChannel('vega/local-alerts');
Future<bool> output(String method, Object? value) async =>
    await _alerts.invokeMethod<bool>(method, value) ?? false;

bool trustFailure(Object error) => error is TlsException;
http.Client client(List<int> ca) {
  // Trust only the root transferred by the player, never an unverified leaf.
  // The host exports DER. The Dart 3.14 iOS simulator also needs PEM,
  // despite the DER-only note in SecurityContext's documentation.
  final lines = RegExp('.{1,64}')
      .allMatches(base64Encode(ca))
      .map((m) => m[0])
      .join('\n');
  final pem = ascii.encode(
    '-----BEGIN CERTIFICATE-----\n$lines\n-----END CERTIFICATE-----\n',
  );
  final trust = SecurityContext(withTrustedRoots: false);
  try {
    trust.setTrustedCertificatesBytes(pem);
  } on TlsException {
    throw const LinkError('无法导入证书 · 请重新选择电脑导出的 .cer 文件');
  }
  return IOClient(
    HttpClient(context: trust)
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = (_) => 'DIRECT',
  );
}

Future<LocalHost> startHost(ScreenModel model) async {
  await windowManager.ensureInitialized();
  await windowManager.setTitle('VEGA   /   多屏座舱');
  final exe = File(Platform.resolvedExecutable).parent.uri
      .resolve('vega-host.exe')
      .toFilePath();
  await windowManager.setPreventClose(true);
  try {
    final host = await PipeHost.start(exe);
    final tray = DesktopTray(host, model);
    await tray.install();
    host._tray = tray;
    try {
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
      model.window = (
        drag: windowManager.startDragging,
        minimize: tray.collapse,
        close: tray.collapse,
      );
    } catch (_) {
      // If custom chrome isn't supported keep the standard Windows buttons.
      model.window = null;
    }
    return host;
  } catch (_) {
    await windowManager.setPreventClose(false);
    rethrow;
  }
}

class PipeHost implements LocalHost {
  PipeHost._(this._process)
    : _lines = StreamIterator(
        _process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ) {
    unawaited(_process.stderr.drain<void>());
  }
  static Future<PipeHost> start(
    String path, {
    Map<String, String>? environment,
  }) async =>
      PipeHost._(await Process.start(path, [], environment: environment));
  final Process _process;
  final StreamIterator<String> _lines;
  DesktopTray? _tray;
  Future<void> _pending = Future.value();
  bool _closed = false;
  @override
  void Function()? stopped;
  @override
  void summary(String text) => _tray?.update(text);

  // At most one read outstanding. Commands wait for its bounded 200 ms, not a
  // Flutter frame. A bad pipe cannot be reused for a later request.
  @override
  Future<dynamic> request(String op, [Json args = const {}]) {
    final result = _pending.then((_) async {
      if (_closed || (_quitting != null && op != 'quit')) {
        throw const LinkError('本机核心已关闭');
      }
      try {
        _process.stdin.add(utf8.encode('${jsonEncode({'op': op, ...args})}\n'));
        if (!await _lines.moveNext().timeout(const Duration(seconds: 8))) {
          throw const FormatException();
        }
        final reply = jsonDecode(_lines.current) as Json;
        if (reply['error'] case final String reason) throw LinkError(reason);
        if (!reply.containsKey('ok')) throw const FormatException();
        return reply['ok'];
      } on LinkError {
        rethrow;
      } catch (_) {
        _closed = true;
        unawaited(_process.stdin.close().catchError((_) {}));
        throw const LinkError('本机核心中断 · 请重启 VEGA');
      }
    });
    _pending = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<void>? _quitting;
  @override
  Future<void> quit() => _quitting ??= _quit();
  Future<void> _quit() async {
    _tray?.beginExit();
    try {
      if (!_closed) await request('quit').timeout(const Duration(seconds: 5));
    } on Object {
      // EOF also requests graceful shutdown, including the final recording.
    } finally {
      _closed = true;
      // Do not wait for the child to exit with a paused stdout subscription.
      unawaited(_lines.cancel().catchError((_) {}));
      unawaited(_process.stdin.close().catchError((_) {}));
      try {
        await _process.exitCode.timeout(const Duration(seconds: 4));
      } on TimeoutException {
        // The host also owns EOF teardown. A stuck pipe must not pin the UI.
      } finally {
        await _tray?.dispose();
      }
    }
  }
}

class DesktopTray with WindowListener, TrayListener {
  DesktopTray(this.host, this.model, {WindowManager? window, TrayManager? tray})
    : window = window ?? windowManager,
      tray = tray ?? trayManager;
  final LocalHost host;
  final ScreenModel model;
  final WindowManager window;
  final TrayManager tray;
  bool _explained = false, _collapsing = false;
  bool available = false, closing = false;
  String last = '未连接';
  Timer? _status;
  bool _reading = false;
  @override
  void onWindowMinimize() => unawaited(collapse(minimized: true));

  void _trackBackground() {
    if (closing) return;
    _status ??= Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_reading || closing) return;
      _reading = true;
      try {
        update(await host.request('summary') as String);
      } catch (_) {
        update('本机核心已关闭');
      } finally {
        _reading = false;
      }
    });
  }

  @override
  void onWindowRestore() {
    _status?.cancel();
    _status = null;
  }

  Future<void> install() async {
    window.addListener(this);
    try {
      tray.addListener(this);
      await tray.setIcon('assets/icon.ico');
      await tray.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show', label: '恢复座舱'),
            MenuItem(key: 'devices', label: '已连接设备'),
            MenuItem(key: 'stop', label: '停止全部共享'),
            MenuItem(key: 'exit', label: '彻底退出 VEGA'),
          ],
        ),
      );
      await tray.setToolTip('VEGA · $last');
      available = true;
    } catch (_) {
      available = false;
    }
  }

  void update(String text) async {
    if (closing || !available || last == text) return;
    last = text;
    try {
      await tray.setToolTip('VEGA · $text');
    } catch (_) {
      available = false;
      await restore();
    }
  }

  Future<void> restore() async {
    if (closing) return;
    onWindowRestore();
    await window.show();
    await window.restore();
    await window.focus();
  }

  @override
  void onWindowClose() => unawaited(collapse());

  Future<bool> _hasIcon() async {
    try {
      return available && (await tray.getBounds())?.isEmpty == false;
    } catch (_) {
      return false;
    }
  }

  // Native WM_SIZE arrives *after* Windows minimized the window. Make the
  // first-use prompt visible, and never minimize again on the fallback event.
  Future<void> collapse({bool minimized = false}) async {
    if (closing || _collapsing) return;
    _collapsing = true;
    try {
      if (await _hasIcon()) {
        if (!_explained) {
          if (minimized) {
            await restore();
            minimized = false;
          }
          if (await model.confirmTray?.call() != true || closing) return;
        }
        if (await _hasIcon() && !closing) {
          try {
            await window.hide();
            _explained = true;
            _trackBackground();
            return;
          } catch (_) {
            // Keep the taskbar entry when Explorer cannot hide this window.
          }
        }
      }
      if (closing) return;
      if (!minimized) await window.minimize();
      _trackBackground();
    } finally {
      _collapsing = false;
    }
  }

  @override
  void onTrayIconMouseDown() => unawaited(restore());
  @override
  void onTrayIconRightMouseDown() {
    if (closing) return;
    // Windows-only: this pinned plugin uses SetForegroundWindow before TrackPopupMenu.
    // ignore: deprecated_member_use
    unawaited(tray.popUpContextMenu(bringAppToFront: true));
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    if (closing) return;
    switch (menuItem.key) {
      case 'show':
        await restore();
      case 'devices':
        await restore();
        if (!closing) model.openDevices?.call();
      case 'stop':
        try {
          await host.request('stop');
          host.stopped?.call();
        } catch (_) {
          await restore();
        }
      case 'exit':
        beginExit();
        try {
          await host.quit().timeout(const Duration(seconds: 10));
        } on Object {
          // Closed or unreachable host: still remove the notification icon.
        } finally {
          await dispose();
        }
    }
  }

  void beginExit() {
    if (closing) return;
    closing = true;
    onWindowRestore();
  }

  Future<void>? _disposing;
  Future<void> dispose() => _disposing ??= _closeWindow();

  Future<void> _closeWindow() async {
    beginExit();
    // tray_manager iterates the live listener list during WM_COMMAND.
    // Unregister only after the menu callback has returned to the plugin.
    await Future<void>.value();
    window.removeListener(this);
    tray.removeListener(this);
    const limit = Duration(seconds: 1);
    try {
      await tray.destroy().timeout(limit);
    } on Object {
      // Explorer can disappear during shutdown. Never block on the tray.
    }
    try {
      // On Windows destroy() just posts WM_QUIT. Post a real close instead,
      // so WM_DESTROY tears the Flutter engine down before COM exits.
      await window.setPreventClose(false).timeout(limit);
      await window.close().timeout(limit);
    } on Object {
      await window.destroy().timeout(limit);
    }
  }
}
