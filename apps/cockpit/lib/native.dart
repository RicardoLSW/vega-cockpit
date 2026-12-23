import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'model.dart';

bool get desktop => Platform.isWindows;
bool trustFailure(Object error) => error is TlsException;
http.Client client(List<int> ca) {
  // Trust only the root transferred by the player, never an unverified leaf.
  // The exported .cer is DER. Dart's non-iOS TLS backend expects PEM.
  final lines = RegExp('.{1,64}')
      .allMatches(base64Encode(ca))
      .map((m) => m[0])
      .join('\n');
  final pem = ascii.encode(
    '-----BEGIN CERTIFICATE-----\n$lines\n-----END CERTIFICATE-----\n',
  );
  final trust = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificatesBytes(pem);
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
    final tray = _Tray(host);
    await tray.install();
    host._tray = tray;
    try {
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
      model.window = (
        drag: windowManager.startDragging,
        minimize: windowManager.minimize,
        close: windowManager.close,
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
  _Tray? _tray;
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
      if (_closed) throw const LinkError('本机核心已关闭');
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
        await _process.stdin.close().catchError((_) {});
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
    try {
      if (!_closed) await request('quit');
    } on LinkError {
      // A missing reply still goes through the host's EOF shutdown.
      summary('核心失联 · 正在退出');
    } finally {
      _closed = true;
      try {
        await _process.stdin.close();
        await _process.exitCode.timeout(const Duration(seconds: 5));
      } finally {
        await _tray?.dispose();
      }
    }
  }
}

class _Tray with WindowListener, TrayListener {
  _Tray(this.host);
  final PipeHost host;
  bool available = false, closing = false;
  String last = '未连接';
  Timer? _status;
  bool _reading = false;
  @override
  void onWindowMinimize() {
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
    windowManager.addListener(this);
    try {
      trayManager.addListener(this);
      await trayManager.setIcon('assets/icon.ico');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show', label: '还原 VEGA · 管理设备'),
            MenuItem(key: 'stop', label: '停止全部共享'),
            MenuItem(key: 'exit', label: '退出 VEGA'),
          ],
        ),
      );
      await trayManager.setToolTip('VEGA · $last');
      available = true;
    } catch (_) {
      available = false;
    }
  }

  void update(String text) async {
    if (!available || last == text) return;
    last = text;
    try {
      await trayManager.setToolTip('VEGA · $text');
    } catch (_) {
      available = false;
      await restore();
    }
  }

  Future<void> restore() async {
    onWindowRestore();
    await windowManager.show();
    await windowManager.restore();
    await windowManager.focus();
  }

  @override
  void onWindowClose() async {
    if (closing) return;
    try {
      if (available && (await trayManager.getBounds())?.isEmpty == false) {
        await windowManager.hide();
        onWindowMinimize();
        return;
      }
    } catch (_) {
      available = false;
    }
    await windowManager.minimize();
  }

  @override
  void onTrayIconMouseDown() => unawaited(restore());
  @override
  void onTrayIconRightMouseDown() =>
      // Windows-only: this pinned plugin uses SetForegroundWindow before TrackPopupMenu.
      // ignore: deprecated_member_use
      unawaited(trayManager.popUpContextMenu(bringAppToFront: true));
  @override
  void onTrayMenuItemClick(MenuItem item) async {
    switch (item.key) {
      case 'show':
        await restore();
      case 'stop':
        try {
          await host.request('stop');
          host.stopped?.call();
        } catch (_) {
          await restore();
        }
      case 'exit':
        await host.quit();
    }
  }

  Future<void> dispose() async {
    closing = true;
    _status?.cancel();
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    try {
      await trayManager.destroy();
    } finally {
      await windowManager.destroy();
    }
  }
}
