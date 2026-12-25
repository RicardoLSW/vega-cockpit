import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'model.dart';

@Native<Pointer<Utf8> Function(Pointer<Utf8>)>(symbol: 'vega_request')
external Pointer<Utf8> _request(Pointer<Utf8> input);
@Native<Void Function(Pointer<Utf8>)>(symbol: 'vega_free')
external void _free(Pointer<Utf8> output);

// One background isolate owns the bounded native reads. Never forward raw
// errors, which could contain a serialized request or parts of a game frame.
void _worker(SendPort ready) async {
  final requests = ReceivePort();
  ready.send(requests.sendPort);
  await for (final item in requests) {
    final (command, reply) = item as (Json, SendPort);
    final input = jsonEncode(command).toNativeUtf8();
    try {
      final result = _request(input);
      try {
        reply.send(jsonDecode(result.toDartString()));
      } finally {
        _free(result);
      }
    } catch (_) {
      reply.send({'error': '直连核心不可用 · 请核对安装文件'});
    } finally {
      final bytes = input.cast<Uint8>().asTypedList(input.length);
      bytes.fillRange(0, bytes.length, 0);
      malloc.free(input);
    }
    if (command['op'] == 'disconnect') requests.close();
  }
}

Future<SendPort> _spawn() async {
  final ready = ReceivePort();
  try {
    await Isolate.spawn(_worker, ready.sendPort);
    return await ready.first.timeout(const Duration(seconds: 5)) as SendPort;
  } finally {
    ready.close();
  }
}

Json _profile(Json data) {
  final address = data['address'], port = data['port'], secret = data['secret'];
  final ip = address is String
      ? InternetAddress.tryParse(address.trim())
      : null;
  if (ip == null ||
      ip.type != InternetAddressType.IPv4 ||
      ip.address != address.trim()) {
    throw const LinkError('请输入游戏电脑的私网 IPv4 地址');
  }
  final bytes = ip.rawAddress;
  if (!(ip.address == '127.0.0.1' ||
      bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168))) {
    throw const LinkError('仅支持游戏电脑的私网 IPv4 地址');
  }
  if (port is! int || port < 1024 || port > 65535) {
    throw const LinkError('端口须在 1024–65535 之间');
  }
  if (secret is! String || !RegExp(r'^[ -~]{1,128}$').hasMatch(secret.trim())) {
    throw const LinkError('请从游戏重新复制遥测口令');
  }
  return {'address': ip.address, 'port': port, 'secret': secret.trim()};
}

/// One verified game profile per device. Never interpret an old display
/// certificate, URL or pairing credential as a game endpoint.
class DirectHost implements LocalHost {
  DirectHost({this.transport});
  final Future<Json> Function(Json)? transport;
  static const _key = 'vega.game.direct.v1';
  static const _vault = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  SendPort? _workerPort;
  Json? _current;
  bool _pending = false, _stored = false, _paused = false;
  Future<void> _queue = Future.value();

  @override
  void summary(String text) {}
  @override
  Future<void> quit() async {
    await request('disconnect');
  }

  Future<Json> _call(Json command) async {
    if (transport case final call?) return call(command);
    if (_workerPort == null && command['op'] == 'disconnect') return {};
    final port = _workerPort ??= await _spawn();
    final reply = ReceivePort();
    try {
      port.send((command, reply.sendPort));
      final data =
          await reply.first.timeout(const Duration(seconds: 8)) as Json;
      if (data['error'] case final String reason) throw LinkError(reason);
      return data['ok'] as Json? ?? {};
    } finally {
      reply.close();
      if (command['op'] == 'disconnect') _workerPort = null;
    }
  }

  // Serialize vault operations as well as transport. A late first frame must
  // not overwrite a more recent forget/disconnect or a new profile.
  @override
  Future<dynamic> request(String op, [Json args = const {}]) {
    final result = _queue.then((_) => _handle(op, args));
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<Json?> _handle(String op, Json args) async {
    switch (op) {
      case 'hello':
      case 'saved':
        final hello = {'version': 3, 'vault': true};
        Json profile;
        try {
          final value = await _vault.read(key: _key);
          if (value == null && op == 'hello') return hello;
          profile = _profile(jsonDecode(value!) as Json);
        } catch (_) {
          if (op == 'hello') {
            return {...hello, 'warning': '无法读取已保存的连接，请重新输入或忘记口令'};
          }
          throw const LinkError('无法读取已保存的连接');
        }
        await _connect(profile, stored: true);
        return {...hello, 'port': profile['port']};
      case 'connect':
        await _connect(_profile(args), remember: args['remember'] == true);
      case 'read':
        final result = await _call({'op': 'read', ...args});
        final status = result['frame']['status'];
        if (status == 'connected' && _pending) {
          _pending = false;
          try {
            await _vault.write(key: _key, value: jsonEncode(_current!));
            _stored = true;
            result['credential'] = 'saved';
          } catch (_) {
            result['warning'] = '已连接，但口令保存失败';
          }
        } else if (status == 'unauthenticated' && _stored) {
          try {
            await _forget();
            result['credential'] = 'forgotten';
          } catch (_) {
            result['credential'] = 'forget_failed';
          }
        }
        return result;
      case 'action':
        if (_paused || _current == null) throw const LinkError('未连接');
        return _call({'op': 'action', ...args});
      case 'forget':
        await _forget();
      case 'pause':
        _paused = true;
        await _call({'op': 'disconnect'});
      case 'resume':
        if (_paused && _current != null) {
          await _call({'op': 'connect', ..._current!});
        }
        _paused = false;
      case 'disconnect':
        _current = null;
        _pending = _stored = _paused = false;
        await _call({'op': 'disconnect'});
      default:
        throw const LinkError('不支持的直连请求');
    }
    return null;
  }

  Future<void> _connect(
    Json profile, {
    bool stored = false,
    bool remember = false,
  }) async {
    await _call({'op': 'connect', ...profile});
    _current = profile;
    _stored = stored;
    _pending = remember;
    _paused = false;
  }

  Future<void> _forget() async {
    _pending = false;
    try {
      await _vault.delete(key: _key);
      _stored = false;
    } catch (_) {
      throw const LinkError('未能清除口令，请重试');
    }
  }
}
