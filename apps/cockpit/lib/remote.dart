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

// The desktop exports the public TLS root, not a code granting access.
({String origin, List<int> root}) parseConnection(String text) {
  const invalid = LinkError('请粘贴电脑复制的连接信息，或导入连接文件');
  final parts = text.trim().split('#ca=');
  if (parts.length != 2 || parts.last.isEmpty || parts.last.length > 22000) {
    throw invalid;
  }
  final origin = displayOrigin(parts.first).origin;
  try {
    final bytes = base64Url.decode(base64Url.normalize(parts.last));
    if (bytes.isEmpty || bytes.length > 16384) throw invalid;
    return (origin: origin, root: bytes);
  } on FormatException {
    throw invalid;
  }
}

class Remote {
  Remote(this.origin, this.root, this.screen, this.changed);
  final Uri origin;
  final List<int> root;
  final ScreenModel screen;
  final VoidCallback changed;
  bool approved = false, ended = false;
  String proof = '', _cookie = '';
  String? _trust;
  bool _restoring = false;
  bool _liveManual = false;
  bool get restoring => _restoring;
  bool get canRemember => _trust != null;
  String get profile => kIsWeb
      ? 'auto'
      : jsonEncode({
          'origin': origin.origin,
          'root': base64Encode(root),
          'trust': _trust,
        });

  factory Remote.saved(String value, ScreenModel screen, VoidCallback changed) {
    if (kIsWeb) {
      return Remote(displayOrigin(Uri.base.origin), const [], screen, changed)
        .._trust = 'auto'
        .._restoring = true;
    }
    final data = jsonDecode(value) as Json;
    final token = data['trust'] as String;
    final root = base64Decode(data['root'] as String);
    if (!RegExp(r'^__Host-vega3trust=[a-f0-9]{32}$').hasMatch(token) ||
        root.isEmpty ||
        root.length > 16384) {
      throw const LinkError('连接记录无效，请重新配对');
    }
    return Remote(
        displayOrigin(data['origin'] as String),
        root,
        screen,
        changed,
      )
      .._trust = token
      .._restoring = true;
  }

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
    if (screen.history != 'manage' ||
        (write
            ? _archiveWrite != null
            : !const {'current', 'index', 'open'}.contains(mode))) {
      throw const LinkError('请核对黑匣子连接或等待上次操作完成');
    }
    if (ended ||
        !approved ||
        _open == null ||
        _grant == null ||
        _archive.length >= 2) {
      throw const LinkError('黑匣子不可用 · 请检查本屏连接');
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
        throw const LinkError('设备连接已变更');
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
    if (ended || !_liveManual || _open == null || _action != null) {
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
    bool remember = false,
    Json? command,
  }) async {
    final post = name != 'protocol' && name != 'live';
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
      if (name != 'protocol') 'X-Vega-Screen': _screenKey,
      if (!kIsWeb) 'Origin': origin.origin,
      if (!kIsWeb && name == 'resume') 'Cookie': _trust!,
      if (!kIsWeb && name != 'resume' && _cookie.isNotEmpty) 'Cookie': _cookie,
      if (remember) 'X-Vega-Remember': '1',
      'X-Vega-Pair': ?code,
      if (code != null || name == 'connect') 'X-Vega-Device': device,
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
    if (response.statusCode == 409) {
      throw const LinkError('已有待确认设备或设备已满，请在电脑检查设备列表');
    }
    if (response.statusCode == 403) {
      if (name == 'resume') throw const LinkError('电脑已忘记本屏或连接已过期，请重新连接');
      if (name == 'archive') throw const LinkError('黑匣子操作被拒绝 · 请检查配对状态');
      throw const LinkError('邀请已失效或被拒绝 · 请在电脑重新邀请');
    }
    if (response.statusCode != (post && command == null ? 204 : 200)) {
      throw const LinkError('连接被拒绝 · 请检查共享地址');
    }
    return response;
  }

  String _responseCookie(http.StreamedResponse response, String name) {
    final values = response.headers['set-cookie']?.split(',') ?? const [];
    for (final value in values) {
      final field = value.split(';').first.trim();
      if (field.startsWith('$name=') &&
          RegExp(r'^[a-f0-9]{32}$')
              .hasMatch(field.substring(name.length + 1))) {
        return field;
      }
    }
    throw const LinkError('未收到设备会话');
  }

  Future<void> pair(String code, String device, {bool remember = false}) async {
    if (code.isNotEmpty && !RegExp(r'^\d{8}$').hasMatch(code)) {
      throw const LinkError('邀请码无效');
    }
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
      if (meta['unified'] != true ||
          meta['deck'] != 1 ||
          meta['history'] != 1) {
        throw const LinkError('请更新电脑端并主动连接游戏，再配对全部工作站');
      }
      if (ended) return;
      final quick = code.isEmpty;
      if (quick && meta['quick'] != 1) throw const LinkError('请先更新电脑端再连接');
      final result = await _send(
        client,
        quick ? 'connect' : 'pair',
        code: quick ? null : code,
        device: device,
        remember: quick && remember,
      );
      if (!kIsWeb) _cookie = _responseCookie(result, '__Host-vega3');
      if (quick && remember) {
        _trust = kIsWeb ? 'auto' : _responseCookie(result, '__Host-vega3trust');
      }
    } finally {
      client.close();
      _open = null;
    }
  }

  void pause() {
    _liveManual = false;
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
    http.Client? client;
    var access = false, manual = false;
    try {
      client = _open = platform.client(root);
      if (_restoring) {
        final restored = await _send(client, 'resume');
        if (epoch != _epoch) return;
        if (!kIsWeb) _cookie = _responseCookie(restored, '__Host-vega3');
        await restored.stream.drain<void>();
        if (epoch != _epoch) return;
        _restoring = false;
      }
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
            // A restarted host or an expired screen can renew once. A second
            // browser tab must not fight the current tab for its session.
            if (!kIsWeb && approved && canRemember) {
              approved = false;
              _restoring = true;
              changed();
              throw TimeoutException('renew');
            }
            throw const LinkError('设备已断开或授权过期 · 请重新配对');
          case 'stale':
            throw TimeoutException('gap');
          case 'access':
            final slot = jsonDecode(data) as Json;
            approved = access = slot['approved'] == true;
            _liveManual = manual = access && slot['manual'] == true;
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
      client?.close();
      if (epoch == _epoch) {
        _open = null;
        _liveManual = false;
      }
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
  bool afterUpdate = false;
  String? hostBuild;
  Remote? remote;
  bool vault = false,
      saved = false,
      active = false,
      restored = false,
      visible = true,
      busy = false;
  String message = '';
  Json? sharing;
  int _generation = 0, _connectionAttempt = 0;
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
    if (!desktop && pipe == null) {
      if (remote != null) return;
      final generation = _connectionAttempt;
      try {
        final saved = await platform.readConnection();
        if (_disposed || generation != _connectionAttempt || saved == null) {
          return;
        }
        final link = Remote.saved(saved, screen, _remoteChanged);
        remembered = true;
        remote = link;
        if (visible) link.resume();
      } on Object {
        message = '无法读取上次连接，可重新配对';
      }
      return;
    }
    host = pipe ?? await platform.startHost(screen);
    host!.stopped = () {
      sharing = null;
      notifyListeners();
    };
    final info = await host!.request('hello', {
      'version': 3,
      if (afterUpdate) 'after_update': true,
    }) as Json;
    if (info['version'] != 3) throw const LinkError('主机版本不兼容');
    if (info['warning'] == null) hostBuild = info['build'] as String?;
    screen.setHistory('manage');
    vault = info['vault'] == true;
    saved = info['port'] != null || info['saved'] == true;
    message = info['warning'] ?? '';
    if (saved && !afterUpdate) _start(automatic: true);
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
          '${screen.frame.message} · ${counts == null ? '共享已关闭' : '已连接 ${counts[0]} · 待确认 ${counts[1]}'}$recording',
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

  bool remembered = false;
  Future<void> _saving = Future.value();
  Remote? _savingFor;

  // Save only after the desktop has confirmed the screen, never while pending.
  // Serialize storage with forget so a late platform callback cannot undo it.
  void _remoteChanged() {
    final link = remote;
    if (link != null &&
        link.approved &&
        link.canRemember &&
        !remembered &&
        _savingFor != link) {
      _savingFor = link;
      _saving = _saving.then((_) async {
        if (remote != link || link.ended) return;
        try {
          await platform.writeConnection(link.profile);
          if (remote == link) remembered = true;
        } on Object {
          message = '已连接，但未能安全保存；下次请重新连接';
        }
        notifyListeners();
      });
    }
    if (link != null &&
        link.ended &&
        link.canRemember &&
        (!kIsWeb || link.restoring)) {
      unawaited(_forgetConnection());
    }
    notifyListeners();
  }

  Future<void> _forgetConnection() {
    remembered = false;
    _savingFor = null;
    return _saving = _saving.then((_) async {
      try {
        await platform.writeConnection(null);
      } on Object {
        message = '清除本屏连接失败，请在电脑移除本屏';
      }
      notifyListeners();
    });
  }

  Future<void> pair(
    String address,
    List<int> root,
    String code,
    String device, {
    bool remember = false,
  }) async {
    final origin = displayOrigin(address);
    if (remote != null) await disconnect();
    if (_disposed) return;
    final generation = ++_connectionAttempt;
    final link = Remote(origin, root, screen, _remoteChanged);
    await link.pair(code, device, remember: remember);
    if (_disposed || generation != _connectionAttempt) return;
    remote = link;
    if (visible) link.resume();
  }

  Future<void> disconnect() async {
    _connectionAttempt++;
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
      if (prior.canRemember) await _forgetConnection();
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
