import 'dart:async';

import 'package:flutter/foundation.dart';

import 'direct.dart';
import 'native.dart' as platform;
import 'model.dart';
import 'reminders.dart';

class Session extends ChangeNotifier {
  final screen = ScreenModel(reminders: Reminders(platform.output));
  Session() {
    screen.sendAction = (command) async {
      if (!connected || !visible || busy) throw const LinkError('本屏操作已锁定');
      return await host!.request('action', {'command': command}) as Json;
    };
  }
  LocalHost? host;
  bool afterUpdate = false;
  String? hostBuild;
  bool vault = false,
      saved = false,
      active = false,
      visible = true,
      busy = false;
  String message = '';
  int _generation = 0;
  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  bool get desktop => host == null ? platform.desktop : host is! DirectHost;
  bool get appleMobile => defaultTargetPlatform == TargetPlatform.iOS;
  bool get connected => active;
  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    busy = true;
    message = '';
    notifyListeners();
    try {
      await work();
    } on LinkError catch (e) {
      message = e.reason;
    } catch (_) {
      message = '连接失败 · 请检查游戏遥测和本机安装文件';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> startup([LocalHost? pipe]) async {
    host = pipe ?? (desktop ? await platform.startHost(screen) : DirectHost());
    if (_disposed) {
      await host!.quit();
      return;
    }
    final info = await host!.request('hello', {
      'version': 3,
      if (afterUpdate) 'after_update': true,
    }) as Json;
    if (_disposed) return;
    if (info['version'] != 3) throw const LinkError('直连核心版本不兼容');
    if (info['warning'] == null) hostBuild = info['build'] as String?;
    vault = info['vault'] == true;
    saved = info['port'] != null || info['saved'] == true;
    message = info['warning'] ?? '';
    if (saved && !afterUpdate) _start();
  }

  Future<void> connect([Json? args]) async {
    if (host == null) throw const LinkError('直连核心未启动 · 请重启应用');
    await host!.request(
      args == null ? 'saved' : 'connect',
      args ?? {'manual': true},
    );
    if (!_disposed) _start();
  }

  void _start() {
    active = true;
    screen.clear('正在连接游戏');
    if (!visible && host is DirectHost) unawaited(_pause());
    unawaited(_poll(++_generation));
  }

  Future<void> _poll(int generation) async {
    final local = host!;
    var refresh = true;
    while (generation == _generation && visible && active) {
      try {
        final reply =
            await local.request('read', {if (refresh) 'refresh': true}) as Json;
        refresh = false;
        if (generation != _generation) return;
        screen.receive(reply['frame'] as Json);
        local.summary(screen.frame.message);
        if (reply['credential'] != null || reply['warning'] != null) {
          final result = reply['credential'];
          if (result == 'saved') saved = true;
          if (result == 'forgotten') saved = false;
          message =
              reply['warning'] ??
              switch (result) {
                'saved' => '已记住遥测口令',
                'forgotten' => '无效口令已清除',
                'forget_failed' => '未能清除无效口令',
                'cancelled' => '口令未通过验证',
                _ => '保存失败 · 请先忘记旧口令',
              };
          notifyListeners();
        }
        final status = reply['frame']['status'];
        if (status == 'unauthenticated' || status == 'incompatible') {
          final reason = screen.frame.message;
          await disconnect();
          if (!_disposed) {
            screen.clear(reason);
            notifyListeners();
          }
          return;
        }
      } catch (_) {
        if (generation != _generation) return;
        active = false;
        message = '本机核心中断 · 请重启 VEGA';
        screen.clear(message);
        notifyListeners();
        return;
      }
    }
  }

  Future<void> _pause() async {
    try {
      await host!.request('pause');
    } catch (_) {
      if (!_disposed) {
        message = '暂停直连失败，请重新连接';
        notifyListeners();
      }
    }
  }

  Future<void> _resume(int generation) async {
    try {
      if (host is DirectHost) await host!.request('resume');
      if (generation == _generation) await _poll(generation);
    } catch (_) {
      if (generation != _generation) return;
      active = false;
      screen.clear('恢复连接失败，请重新连接');
      notifyListeners();
    }
  }

  void visibility(bool show) {
    if (visible == show) return;
    visible = show;
    if (show) {
      if (active) unawaited(_resume(++_generation));
    } else {
      _generation++;
      screen.clear('等待新帧');
      if (active && host is DirectHost) unawaited(_pause());
    }
  }

  Future<void> forget() async {
    await host!.request('forget');
    saved = false;
    message = '遥测口令已清除';
  }

  Future<void> disconnect() async {
    _generation++;
    active = false;
    screen.clear('已断开');
    notifyListeners();
    await host?.request('disconnect');
    host?.summary('未连接');
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    if (host is DirectHost) unawaited(host!.quit().catchError((_) {}));
    screen.dispose();
    super.dispose();
  }
}
