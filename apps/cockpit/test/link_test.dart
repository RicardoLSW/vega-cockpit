import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:cockpit/direct.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/native.dart';
import 'package:cockpit/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

Future<void> until(bool Function() ok) async {
  final elapsed = Stopwatch()..start();
  while (!ok()) {
    if (elapsed.elapsed.inSeconds > 5) fail('No transition within 5s');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

class Game {
  final calls = <String>[];
  String status = 'connecting';
  Json? endpoint;
  int sequence = 0;
  Future<Json> request(Json args) async {
    calls.add(args['op']);
    switch (args['op']) {
      case 'connect':
        endpoint = args;
      case 'read':
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return {
          'frame': {
            'status': status,
            if (status == 'connecting') 'linkDetail': 'waiting_frame',
            if (status == 'disconnected') 'linkDetail': 'refused',
            'state': {
              'time': ++sequence,
              'seated': true,
              'pilot': true,
              'speed': 42,
            },
            'deck': {
              'state': 'ready',
              'epoch': 1,
              'ticket': 'synthetic',
              'actions': [
                {'action_name': 'v_lights'},
              ],
            },
          },
        };
      case 'action':
        return {'status': 1};
    }
    return {};
  }

  DirectHost client() => DirectHost(transport: request);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final gameProfile = {
    'address': '192.168.10.42',
    'port': 31234,
    'secret': Random.secure().nextInt(1 << 30).toString(),
    'remember': true,
  };
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('only literal private game endpoints and valid credentials', () async {
    final game = Game();
    final client = game.client();
    for (final bad in [
      for (final address in [
        '0.0.0.0',
        '198.51.100.2',
        '192.168.1.1:2942',
        '::1',
        'example.invalid',
        '172.32.0.2',
        'https://10.1.1.2',
      ])
        {'address': address},
      for (final port in [0, 1023, 65536]) {'port': port},
      for (final password in ['', 'a\nb', '中文', 'a' * 129])
        {'secret': password},
    ]) {
      await expectLater(
        client.request('connect', {...gameProfile, ...bad}),
        throwsA(isA<LinkError>()),
      );
    }
    expect(game.calls, isEmpty);
    for (final address in [
      '127.0.0.1',
      '192.168.0.2',
      '172.16.1.2',
      '172.31.0.1',
      '10.0.0.3',
    ]) {
      await client.request('connect', {...gameProfile, 'address': address});
      expect(game.endpoint!['address'], address);
    }
    await expectLater(client.request('share'), throwsA(isA<LinkError>()));
    await client.quit();
  });

  test(
    'retry and first-frame wait stay locked until telemetry arrives',
    () async {
      final game = Game()..status = 'disconnected';
      final session = Session();
      addTearDown(session.dispose);
      await session.startup(game.client());
      await session.connect(gameProfile);
      await until(() => game.sequence >= 2);
      expect(session.screen.frame.message, contains('拒绝连接'));
      expect(session.active, isTrue);
      expect(session.saved, isFalse);
      game.status = 'connecting';
      await until(() => session.screen.frame.message.contains('等待首帧'));
      expect(session.screen.frame.state, isEmpty);
      expect(session.screen.actions, isEmpty);
      expect(session.saved, isFalse);
      game.status = 'connected';
      await until(() => session.saved);
      expect(session.screen.frame.number('speed'), 42);
      expect(game.calls, isNot(contains('action')));
      expect(game.calls.where((op) => op == 'connect'), hasLength(1));
    },
  );

  test(
    'first verified frame, restore with controls, pause and expired credential',
    () async {
      final game = Game();
      final first = Session();
      await first.startup(game.client());
      await first.connect(gameProfile);
      await until(() => game.calls.contains('read'));
      expect(first.saved, isFalse);
      expect((await game.client().request('hello'))['port'], isNull);
      game.status = 'connected';
      await until(() => first.saved);
      await first.disconnect();
      first.dispose();
      final next = Session();
      addTearDown(next.dispose);
      await next.startup(game.client());
      await until(() => next.screen.deckState == 'ready');
      expect(next.screen.frame.number('speed'), 42);
      expect(next.saved, isTrue);
      expect(game.endpoint!['address'], gameProfile['address']);
      expect(game.endpoint!['port'], gameProfile['port']);
      expect(game.endpoint!['secret'] == gameProfile['secret'], isTrue);
      expect(game.calls, isNot(contains('action')));
      await next.screen.trigger('v_lights', 0, next.screen.deckRevision);
      expect(game.calls.where((s) => s == 'action'), hasLength(1));
      next.visibility(false);
      expect(next.screen.actions, isEmpty);
      expect(next.screen.frame.state, isEmpty);
      await until(() => game.calls.last == 'disconnect');
      next.visibility(true);
      await until(() => next.screen.deckState == 'ready');
      expect(game.calls.where((s) => s == 'action'), hasLength(1));
      game.status = 'unauthenticated';
      await until(() => !next.active);
      expect(next.screen.frame.state, isEmpty);
      expect(next.saved, isFalse);
      expect((await game.client().request('hello'))['port'], isNull);
    },
  );

  test(
    'opt out, cancel pending save, or forget while live: no next startup',
    () async {
      for (final scenario in ['once', 'cancel', 'forget']) {
        final game = Game();
        final client = game.client();
        await client.request('connect', {
          ...gameProfile,
          'remember': scenario != 'once',
        });
        if (scenario == 'cancel') await client.request('forget');
        game.status = 'connected';
        await client.request('read');
        if (scenario == 'forget') await client.request('forget');
        expect((await client.request('read'))['frame']['status'], 'connected');
        await client.quit();
        expect((await game.client().request('hello'))['port'], isNull);
      }
    },
  );

  test('a damaged profile or old pairing never starts a connection', () async {
    FlutterSecureStorage.setMockInitialValues({
      'vega.display.v1': 'old',
      'vega.game.direct.v1': 'not JSON',
    });
    final game = Game();
    final client = game.client();
    expect((await client.request('hello'))['warning'], isNotNull);
    await expectLater(client.request('saved'), throwsA(isA<LinkError>()));
    await client.request('forget');
    expect((await client.request('hello'))['port'], isNull);
    expect(game.calls, isEmpty);
  });

  const root = '../desktop/src-tauri/target/debug';
  final ext = Platform.isWindows ? '.exe' : '';

  final host = '$root/vega-host$ext';
  final native = Platform.environment['VEGA_DIRECT_TEST'] == '1';
  final fixture = native
      ? 'core/target/debug/examples/game_fixture$ext'
      : '$root/examples/desktop_fixture$ext';
  test(
    'official loopback mock → native client → deck; no action on connect',
    () async {
      if (native) {
        // Native symbols in the test runner; on-device the Flutter build hook
        // embeds the matching ABI automatically.
        DynamicLibrary.open('core/target/debug/libvega_direct.dylib');
      }
      final mock = await Process.start(fixture, []);
      addTearDown(() async {
        mock.stdin.writeln('quit');
        await mock.exitCode;
      });
      final lines = StreamIterator(
        mock.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      mock.stdin.writeln(gameProfile['secret']);
      expect(await lines.moveNext(), isTrue);
      final port = int.parse(lines.current);
      mock.stdin.writeln('background');
      final LocalHost client = native
          ? DirectHost()
          : await PipeHost.start(
              host,
              environment: {'VEGA_DISABLE_SAVED_LINK': '1'},
            );
      addTearDown(client.quit);
      final session = Session();
      addTearDown(session.dispose);
      await session.startup(client);
      await expectLater(
        client.request('share', {'address': '127.0.0.1', 'confirmed': true}),
        throwsA(isA<LinkError>()),
      );
      await session.connect({
        if (native) 'address': '127.0.0.1',
        'port': port,
        'secret': gameProfile['secret'],
        'remember': native,
        'manual': true,
      });
      await until(() => session.screen.deckState == 'ready');
      expect(session.screen.frame.state['uec'], '9007199254740993');
      if (native) {
        await session.disconnect();
        await session.startup(client);
        await until(() => session.screen.deckState == 'ready');
      }
      Future<int> triggers() async {
        mock.stdin.writeln('counts');
        expect(await lines.moveNext(), isTrue);
        return int.parse(lines.current.split(' ').last);
      }

      expect(await triggers(), 0);
      session.screen.select('flight');
      await session.screen.trigger('v_lights', 0, session.screen.deckRevision);
      expect(await triggers(), 1);
      mock.stdin.writeln('expire');
      await until(() => !session.active);
      expect(session.saved, isFalse);
      expect(session.screen.actions, isEmpty);
      expect(await triggers(), 1);
    },
    skip: !File(fixture).existsSync() || (!native && !File(host).existsSync()),
  );
}
