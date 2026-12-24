import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'browser.dart' if (dart.library.io) 'native.dart' as platform;
import 'model.dart';
import 'reminders.dart';

Uri displayOrigin(String value) {
  const invalid = LinkError('请输入电脑显示的 HTTPS 私网地址与端口');
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !['', '/', '/v3/'].contains(uri.path) ||
      uri.port < 1024 ||
      uri.port > 65535) {
    throw invalid;
  }
  final parts = uri.host.split('.');
  if (parts.length != 4 ||
      parts.any(
        (s) =>
            !RegExp(r'^(0|[1-9][0-9]{0,2})$').hasMatch(s) || int.parse(s) > 255,
      )) {
    throw invalid;
  }
  final a = int.parse(parts[0]), b = int.parse(parts[1]);
  if (uri.host != '127.0.0.1' &&
      !(uri.port == 39421 &&
          (a == 10 ||
              a == 172 && b >= 16 && b <= 31 ||
              a == 192 && b == 168))) {
    throw invalid;
  }
  return Uri.parse(uri.origin);
}

class Remote {
  Remote(this.origin, this.root, this.screen, this.changed);
  final Uri origin;
  final List<int> root;
  final ScreenModel screen;
  final VoidCallback changed;
  bool approved = false, ended = false;
  bool _deckProtocol = false;
  String proof = '', _cookie = '';
  // The secure HttpOnly cookie is shared by tabs; this random screen binding is not.
  static final _random = Random.secure();
  final _screenKey = base64Url.encode(
    List<int>.generate(24, (_) => _random.nextInt(256)),
  );
  http.Client? _action;
  final _archive = <http.Client>{};
  http.Client? _archiveWrite;
  int? _grant;
  void _history([String access = 'unavailable', int? revision]) {
    for (final request in _archive) {
      request.close();
    }
    _archive.clear();
    _archiveWrite = null;
    _grant = revision;
    screen.setHistory(access);
  }

  Future<Json> archive(Json query) async {
    final generation = screen.historyGeneration;
    final mode = query['mode'];
    final write = const {'start', 'stop', 'trim'}.contains(mode);
    final permitted = switch (mode) {
      'request' => const {
        'locked',
        'denied',
        'revoked',
      }.contains(screen.history),
      'current' ||
      'index' ||
      'open' => screen.history == 'view' || screen.history == 'manage',
      _ => write && screen.history == 'manage' && _archiveWrite == null,
    };
    if (!permitted) throw const LinkError('请核对历史权限或等待上次操作完成');
    if (ended ||
        !approved ||
        _open == null ||
        _grant == null ||
        _archive.length >= 2) {
      throw const LinkError('历史通道不可用 · 请检查本屏授权');
    }
    // At most one passive read and one explicit request; never queue writes.
    final client = platform.client(root);
    _archive.add(client);
    if (write) _archiveWrite = client;
    try {
      final response = await _send(client, 'archive', command: query);
      final result = jsonDecode(
        await response.stream.bytesToString().timeout(
          const Duration(seconds: 3),
        ),
      ) as Json;
      if (generation != screen.historyGeneration) {
        throw const LinkError('历史授权已变更');
      }
      if (result['error'] case final String reason) throw LinkError(reason);
      return result;
    } finally {
      if (identical(client, _archiveWrite)) _archiveWrite = null;
      _archive.remove(client);
      client.close();
    }
  }

  Future<Json> sendAction(Json command) async {
    if (ended || !approved || _open == null || _action != null) {
      throw const LinkError('设备已锁定或仍在处理上一操作');
    }
    final client = _action = platform.client(root);
    try {
      final response = await _send(client, 'action', command: command);
      return jsonDecode(
        await response.stream.bytesToString().timeout(
          const Duration(seconds: 1),
        ),
      ) as Json;
    } on LinkError {
      throw const LinkError('操作未获确认 · 核对授权和游戏状态，不会重试');
    } finally {
      if (identical(_action, client)) _action = null;
      client.close();
    }
  }

  int _epoch = 0;
  http.Client? _open;
  Timer? _retry;
  int _delay = 1;
  String? _assignment;

  Future<http.StreamedResponse> _send(
    http.Client client,
    String name, {
    String? code,
    String device = 'browser',
    Json? command,
  }) async {
    final post = name == 'pair' || name == 'leave' || command != null;
    final req = http.Request(
      post ? 'POST' : 'GET',
      origin.resolve('/api/v3/$name'),
    )..followRedirects = false;
    if (command != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(command);
    }
    req.headers.addAll({
      'X-Vega-Version': '3',
      if (name == 'archive') 'X-Vega-History': '$_grant',
      if (_deckProtocol) 'X-Vega-Screen': _screenKey,
      if (!kIsWeb) 'Origin': origin.origin,
      if (!kIsWeb && _cookie.isNotEmpty) 'Cookie': _cookie,
      'X-Vega-Pair': ?code,
      if (code != null) 'X-Vega-Device': device,
    });
    final http.StreamedResponse response;
    try {
      response = await client.send(req).timeout(const Duration(seconds: 6));
    } catch (error) {
      if (platform.trustFailure(error)) {
        throw const LinkError('证书校验失败 · 请重新导入并核对主机指纹');
      }
      rethrow;
    }
    if (response.statusCode == 426 || response.statusCode == 404) {
      throw const LinkError('版本不兼容 · 请更新电脑和设备端');
    }
    if (response.statusCode == 403) {
      if (name == 'archive') throw const LinkError('历史操作未获授权 · 请在电脑核对权限');
      throw const LinkError('邀请已失效或被拒绝 · 请在电脑重新邀请');
    }
    if (response.statusCode != (post && command == null ? 204 : 200)) {
      throw const LinkError('连接被拒绝 · 请检查共享地址');
    }
    return response;
  }

  Future<void> pair(String code, String device) async {
    if (!RegExp(r'^\d{8}$').hasMatch(code)) throw const LinkError('请输入 8 位邀请码');
    final client = _open = platform.client(root);
    try {
      final response = await _send(client, 'protocol');
      final meta = jsonDecode(
        await response.stream.bytesToString().timeout(
          const Duration(seconds: 4),
        ),
      );
      if (meta['version'] != 3 || meta['access'] != 'display') {
        throw const LinkError('设备协议不兼容');
      }
      if (ended) return;
      _deckProtocol = meta['deck'] == 1;
      final result = await _send(client, 'pair', code: code, device: device);
      if (!kIsWeb) {
        final cookie = result.headers['set-cookie']?.split(';').first ?? '';
        if (!RegExp(r'^__Host-vega3=[a-f0-9]{32}$').hasMatch(cookie)) {
          throw const LinkError('未收到设备会话');
        }
        _cookie = cookie;
      }
    } finally {
      client.close();
      _open = null;
    }
  }

  void pause() {
    _epoch++;
    _history();
    _retry?.cancel();
    _action?.close();
    _action = null;
    _open?.close();
    _open = null;
    screen.clear('等待新的主机帧');
  }

  void resume() {
    if (ended) return;
    pause();
    unawaited(_read(_epoch));
  }

  Future<void> _read(int epoch) async {
    final client = _open = platform.client(root);
    var access = false, manual = false;
    try {
      final response = await _send(client, 'live');
      if (response.headers['content-type']?.startsWith('text/event-stream') !=
          true) {
        throw const LinkError('设备协议不兼容');
      }
      String event = '';
      Json? deck;
      final lines = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 4));
      await for (final line in lines) {
        if (epoch != _epoch) return;
        if (line.startsWith('event:')) event = line.substring(6).trim();
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        switch (event) {
          case 'denied':
            throw const LinkError('设备已断开或授权过期 · 请重新配对');
          case 'stale':
            throw TimeoutException('gap');
          case 'access':
            final slot = jsonDecode(data) as Json;
            approved = access = slot['approved'] == true;
            manual = _deckProtocol && access && slot['manual'] == true;
            deck = null;
            proof = slot['proof'] as String;
            final assignment = '${slot['id']}:${slot['revision']}';
            if (access && assignment != _assignment) {
              _assignment = assignment;
              if (slot['panel'] != 'resume') {
                screen.select(
                  slot['panel'] == 'follow' ? null : slot['panel'] as String,
                );
              }
            }
            screen.clear(approved ? '已授权 · 等待遥测' : '等待电脑确认 · $proof');
            changed();
          case 'history':
            if (!access) throw const LinkError('尚未授权');
            final grant = jsonDecode(data) as Json;
            _history(grant['access'] as String, grant['revision'] as int);
          case 'status':
            if (!access) throw const LinkError('尚未授权');
            screen.clear(links[data] ?? '等待主机连接');
          case 'deck':
            if (!manual) throw const LinkError('本屏未获操控授权');
            deck = jsonDecode(data) as Json?;
          case 'frame':
            if (!access) throw const LinkError('尚未授权');
            _delay = 1;
            final packet = jsonDecode(data) as Json;
            packet['deck'] = deck;
            deck = null;
            screen.receive(packet);
        }
        event = '';
      }
    } on LinkError catch (e) {
      if (epoch != _epoch) return;
      ended = true;
      approved = false;
      proof = '';
      _cookie = '';
      _history();
      screen.clear(e.reason);
      changed();
      return;
    } catch (_) {
      // Transport loss is retryable. Never retry an invitation or replay data.
    } finally {
      client.close();
      if (epoch == _epoch) _open = null;
    }
    if (epoch != _epoch) return;
    _history();
    screen.clear('主机连接中断 · $_delay 秒后重连');
    _retry = Timer(Duration(seconds: _delay), resume);
    if (_delay < 8) _delay *= 2;
  }

  Future<void> leave() async {
    final active = !ended;
    cancel();
    if (!active) return;
    final client = platform.client(root);
    try {
      await _send(client, 'leave');
    } finally {
      _cookie = '';
      client.close();
    }
  }

  void cancel() {
    ended = true;
    approved = false;
    proof = '';
    pause();
  }
}

/// Coordinates only the current screen. The Rust pump continues when no UI reads.
class Session extends ChangeNotifier {
  final screen = ScreenModel(reminders: Reminders(platform.output));
  Session() {
    screen.archive = (query) async {
      if (!visible || _disposed) throw const LinkError('本屏已暂停');
      if (remote case final device?) return device.archive(query);
      if (host == null) throw const LinkError('请先配对设备');
      return await host!.request('archive', {'query': query}) as Json;
    };
    screen.sendAction = (command) async {
      if (!connected || !visible || busy) throw const LinkError('本屏操作已锁定');
      if (remote case final device?) return device.sendAction(command);
      return await host!.request('action', {'command': command}) as Json;
    };
  }
  LocalHost? host;
  Remote? remote;
  bool vault = false,
      saved = false,
      active = false,
      restored = false,
      visible = true,
      busy = false;
  String message = '';
  Json? sharing;
  int _generation = 0;
  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  bool get desktop => host != null || platform.desktop;
  bool get appleMobile =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get connected => active || remote?.approved == true;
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
      message = desktop ? '本机核心不可用 · 请核对安装文件' : '连接失败 · 核对地址、网络和证书指纹';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> startup([LocalHost? pipe]) async {
    if (!desktop && pipe == null) return;
    host = pipe ?? await platform.startHost(screen);
    host!.stopped = () {
      sharing = null;
      notifyListeners();
    };
    final info = await host!.request('hello', {'version': 3}) as Json;
    if (info['version'] != 3) throw const LinkError('主机版本不兼容');
    screen.setHistory('manage');
    vault = info['vault'] == true;
    saved = info['port'] != null;
    message = info['warning'] ?? '';
    if (saved) _start(automatic: true);
  }

  Future<void> connect([Json? args]) async {
    if (host == null) throw const LinkError('主机未启动 · 请重启应用');
    await host!.request(
      args == null ? 'saved' : 'connect',
      args ?? {'manual': true},
    );
    _start();
  }

  void _start({bool automatic = false}) {
    restored = automatic;
    active = true;
    sharing = null;
    screen.setHistory('manage');
    screen.clear('正在连接本机');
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
        final counts = reply['devices'];
        final recording = reply['recording'] == true ? ' · 记录中' : '';
        local.summary(
          '${screen.frame.message} · ${counts == null ? '未共享' : '已连接 ${counts[0]} · 待确认 ${counts[1]}'}$recording',
        );
        if (reply['credential'] != null || reply['warning'] != null) {
          final result = reply['credential'];
          if (result == 'saved') saved = true;
          if (result == 'forgotten') saved = false;
          message =
              reply['warning'] ??
              switch (result) {
                'saved' => '已安全记住本机口令',
                'forgotten' => '无效口令已清除',
                'forget_failed' => '未能清除无效口令',
                'cancelled' => '口令未通过验证',
                _ => '保存失败 · 请先忘记旧口令',
              };
          notifyListeners();
        }
      } catch (_) {
        if (generation != _generation) return;
        active = false;
        sharing = null;
        message = '本机核心中断 · 请重启 VEGA';
        screen.setHistory('unavailable');
        screen.clear(message);
        notifyListeners();
        return;
      }
    }
  }

  void visibility(bool show) {
    if (visible == show) return;
    visible = show;
    if (host != null) screen.setHistory(show ? 'manage' : 'unavailable');
    if (show) {
      if (active) unawaited(_poll(++_generation));
      remote?.resume();
    } else {
      _generation++;
      remote?.pause();
      screen.clear('等待新帧');
    }
  }

  Future<void> forget() async {
    await host!.request('forget');
    saved = false;
    message = '本机口令已清除';
  }

  Future<void> share(String address) async {
    sharing = await host!.request('share', {
      'address': address,
      'confirmed': true,
    }) as Json;
  }

  Future<void> manage(String action, [String? id, String? panel]) async {
    final server = sharing?['id'];
    if (server == null) return;
    final result = await host!.request('devices', {
      'id': server,
      'action': action,
      'device': id,
      'panel': panel,
    });
    if (sharing?['id'] == server) {
      sharing = result as Json?;
      notifyListeners();
    }
  }

  Future<void> pair(
    String address,
    List<int> root,
    String code,
    String device,
  ) async {
    remote?.cancel();
    final link = Remote(displayOrigin(address), root, screen, notifyListeners);
    remote = null;
    await link.pair(code, device);
    if (_disposed) return;
    remote = link;
    if (visible) link.resume();
  }

  Future<void> disconnect() async {
    _generation++;
    active = false;
    sharing = null;
    final prior = remote;
    remote = null;
    screen.clear('已断开');
    notifyListeners();
    if (host != null) {
      await host!.request('disconnect');
      host!.summary('未连接');
    }
    if (prior != null) {
      try {
        await prior.leave();
      } catch (_) {
        message = '本屏已断开 · 请在电脑撤销设备';
      }
      screen.clear('已断开');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    remote?.cancel();
    screen.dispose();
    super.dispose();
  }
}
