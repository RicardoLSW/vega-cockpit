import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cockpit/native.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/remote.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

Future<void> until(bool Function() ok) async {
  final elapsed = Stopwatch()..start();
  while (!ok()) {
    if (elapsed.elapsed.inSeconds > 5) fail('No state transition within 5s');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

const root = '../desktop/src-tauri/target/debug';
final exe = Platform.isWindows ? '.exe' : '';
final binary = '$root/vega-host$exe';
final fixture = '$root/examples/desktop_fixture$exe';

Future<
  ({
    Session local,
    PipeHost pipe,
    String origin,
    List<int> ca,
    Process mock,
    StreamIterator<String> output,
  })
>
startLoopback() async {
  final home = await Directory.systemTemp.createTemp('vega-test-');
  addTearDown(() => home.delete(recursive: true));
  final downloads = await Directory('${home.path}/Downloads').create();
  if (Platform.isLinux) {
    await File('${home.path}/user-dirs.dirs')
        .writeAsString('XDG_DOWNLOAD_DIR="\$HOME/Downloads"\n');
  }
  final mock = await Process.start(fixture, []);
  addTearDown(() async {
    mock.stdin.writeln('quit');
    await mock.exitCode;
  });
  final output = StreamIterator(
    mock.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  final pass = Random.secure().nextInt(1 << 30).toString();
  mock.stdin.writeln(pass);
  expect(await output.moveNext(), isTrue);
  final port = int.parse(output.current);
  mock.stdin.writeln('background');
  final pipe = await PipeHost.start(
    binary,
    environment: {
      'VEGA_DISABLE_SAVED_LINK': '1',
      'HOME': home.path,
      'XDG_CONFIG_HOME': home.path,
      'XDG_DATA_HOME': home.path,
    },
  );
  addTearDown(pipe.quit);
  await expectLater(
    pipe.request('hello', {'version': 4}),
    throwsA(isA<LinkError>()),
  );
  final local = Session();
  addTearDown(local.dispose);
  await local.startup(pipe);
  expect(local.vault, isFalse);
  expect(local.active, isFalse);
  await expectLater(
    pipe.request('unknown', {'padding': 'x' * 9000}),
    throwsA(isA<LinkError>()),
  );
  expect(await pipe.request('summary'), contains('未连接'));
  await expectLater(
    pipe.request('share', {'address': '127.0.0.1', 'confirmed': false}),
    throwsA(isA<LinkError>()),
  );
  await local.connect({
    'port': port,
    'secret': pass,
    'remember': false,
    'manual': true,
  });
  await until(() => local.screen.frame.number('speed') != null);
  expect(local.screen.frame.state['uec'], '9007199254740993');
  await local.share('127.0.0.1');
  final report = local.sharing!;
  final origin = report['origin'] as String;
  final name = await pipe.request('certificate', {'id': report['id']});
  final file = File('${downloads.path}/$name');
  final ca = await file.readAsBytes();
  expect(sha256.convert(ca).toString().toUpperCase(), report['fingerprint']);
  final untrusted = HttpClient(
    context: SecurityContext(withTrustedRoots: false),
  );
  await expectLater(
    untrusted.getUrl(Uri.parse('$origin/api/v3/protocol')),
    throwsA(isA<HandshakeException>()),
  );
  untrusted.close(force: true);
  return (
    local: local,
    pipe: pipe,
    origin: origin,
    ca: ca,
    mock: mock,
    output: output,
  );
}

void main() {
  test(
    'one confirmed connection survives relaunch, rotates the screen and forgets on disconnect',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final loop = await startLoopback();
      final local = loop.local;
      final first = Session();
      final config = parseConnection(local.sharing!['connection']);
      expect(config.origin, loop.origin);
      expect(config.root, loop.ca);
      await first.pair(config.origin, config.root, '', 'phone', remember: true);
      await until(() => first.remote!.proof.isNotEmpty);
      expect(first.screen.frame.state, isEmpty);
      await local.manage('details');
      final pending = (local.sharing!['devices'] as List).single;
      expect(pending['remember'], true);
      await local.manage('grant', pending['id']);
      await until(() => first.remembered && first.screen.actions.isNotEmpty);
      first.dispose();
      final second = Session();
      addTearDown(second.dispose);
      await second.startup();
      await until(
        () =>
            second.screen.actions.isNotEmpty &&
            second.screen.history == 'manage',
      );
      await local.manage('details');
      expect(local.sharing!['devices'], hasLength(1));
      second.visibility(false);
      second.visibility(true);
      await expectLater(
        second.remote!.sendAction({'ticket': 'stale'}),
        throwsA(isA<LinkError>()),
      );
      await until(() => second.screen.actions.isNotEmpty);
      // Explicitly switching to a one-time connection must not revive the old profile.
      await second.pair(config.origin, config.root, '', 'tablet');
      await until(() => second.remote!.proof.isNotEmpty);
      expect(second.remembered, isFalse);
      await local.manage('details');
      final replacement = (local.sharing!['devices'] as List).single;
      expect(replacement['remember'], false);
      await local.manage('grant', replacement['id']);
      await until(() => second.screen.actions.isNotEmpty);
      await second.disconnect();
      await local.manage('details');
      expect(local.sharing!['devices'], isEmpty);
      final forgotten = Session();
      addTearDown(forgotten.dispose);
      await forgotten.startup();
      expect(forgotten.remote, isNull);
      expect(forgotten.remembered, false);
    },
    skip:
        Platform.isWindows ||
        !File(binary).existsSync() ||
        !File(fixture).existsSync(),
  );
  test('only a selected HTTPS private address or a loopback self-test', () {
    for (final s in [
      'http://127.0.0.1:1133',
      'https://example.org:39421',
      'https://10.0.0.1:443',
      'https://172.32.0.1:39421',
      'https://a@10.1.1.1:39421',
      'https://192.168.0.1:39421/?secret',
      'https://10.0.0.1:39421/other',
    ]) {
      expect(() => displayOrigin(s), throwsA(isA<LinkError>()));
    }
    expect(displayOrigin('https://172.16.7.8:39421/v3/').host, '172.16.7.8');
  });
  test(
    'stale replies never cross a ship/seat boundary or cause a retry',
    () async {
      final screen = ScreenModel()..select('deck');
      addTearDown(screen.dispose);
      final reply = Completer<Json>();
      var calls = 0;
      screen.sendAction = (_) {
        calls++;
        return reply.future;
      };
      void receive(int epoch) => screen.receive({
        'status': 'connected',
        'state': {'pilot': true, 'seated': true, 'key': 'ship$epoch'},
        'deck': {
          'state': 'ready',
          'epoch': epoch,
          'ticket': 'sample',
          'actions': [
            {'action_name': 'v_lights', 'holdable': false},
          ],
        },
      });
      receive(1);
      final firstRevision = screen.deckRevision;
      final sent = screen.trigger('v_lights', 0, firstRevision);
      expect(screen.pending, isTrue);
      receive(1);
      await screen.trigger('v_lights', 0, firstRevision);
      receive(2);
      await screen.trigger('v_lights', 0, firstRevision);
      reply.complete({'status': 1});
      await sent;
      expect(calls, 1);
      expect(screen.pending, isFalse);
      expect(screen.receipt, isEmpty);
      screen.clear('断流');
      expect(screen.command('v_lights', 0), isNull);
    },
  );
  test(
    'Rust stdio + official Mock, private CA, two displays, tray, revoke, quit',
    () async {
      final (:local, :pipe, :origin, :ca, :mock, :output) =
          await startLoopback();
      final tablet = Session(), phone = Session();
      addTearDown(tablet.dispose);
      addTearDown(phone.dispose);
      Future<String> approve(Session device, String kind) async {
        final code = local.sharing!['invite']['code'] as String;
        final pairing = device.pair(origin, ca, code, kind);
        device.visibility(false);
        await pairing;
        expect(device.screen.frame.state, isEmpty);
        device.visibility(true);
        await until(() => device.remote!.proof.isNotEmpty);
        expect(device.screen.frame.state, isEmpty);
        await local.manage('details');
        final slot = (local.sharing!['devices'] as List).last;
        expect(slot['proof'], device.remote!.proof);
        expect(device.screen.actions, isEmpty);
        await local.manage('grant', slot['id'], 'flight');
        await until(
          () =>
              device.screen.frame.number('speed') != null &&
              device.screen.actions.isNotEmpty &&
              device.screen.history == 'manage',
        );
        for (final field in ['uec', 'crime', 'player']) {
          expect(device.screen.frame.state[field], isNotNull);
          expect(
            device.screen.frame.state[field],
            local.screen.frame.state[field],
          );
        }
        expect(
          device.screen.frame.number('radar'),
          local.screen.frame.number('radar'),
        );
        return slot['id'] as String;
      }

      final id = await approve(tablet, 'tablet');
      await local.manage('invite');
      final phoneId = await approve(phone, 'phone');
      await expectLater(
        local.manage('grant', phoneId),
        throwsA(isA<LinkError>()),
      );
      final browser = Session();
      addTearDown(browser.dispose);
      await local.manage('invite');
      await approve(browser, 'browser');
      Future<Json> archive(
        Session device,
        String mode, [
        Json args = const {},
      ]) => device.screen.archive!({'mode': mode, ...args});
      expect((await archive(local, 'index'))['recording'], false);
      expect((await archive(local, 'index'))['ids'], isEmpty);
      for (final device in [phone, tablet, browser]) {
        expect(await archive(device, 'index'), await archive(local, 'index'));
      }
      expect((await archive(tablet, 'start'))['recording'], true);
      expect(phone.screen.actions, isNotEmpty);
      expect(local.screen.actions.first['action_name'], 'v_lights');
      await local.manage('assign', id, 'deck');
      await until(
        () =>
            tablet.screen.station == 'deck' && tablet.screen.actions.isNotEmpty,
      );
      local.visibility(false);
      final speed = tablet.screen.frame.number('speed')!;
      for (final device in [tablet, browser]) {
        device.screen.select('deck');
        await until(() => device.screen.actions.isNotEmpty);
        final command = device.screen.command('v_lights', 0)!;
        expect(device.screen.command('v_lights', 800), isNull);
        expect((await phone.remote!.sendAction(command))['status'], isNull);
        final result = await device.remote!.sendAction(command);
        expect(result['status'], 1);
        await Future<void>.delayed(const Duration(milliseconds: 240));
        expect((await device.remote!.sendAction(command))['status'], isNull);
      }
      expect(phone.screen.command('v_lights', 0), isNull);
      final old = tablet.screen.command('v_lights', 0)!;
      expect(
        (await tablet.remote!.sendAction({...old, 'hold': 800}))['error'],
        contains('不支持'),
      );
      await until(() => (tablet.screen.frame.number('speed') ?? -1) > speed);
      tablet.screen.select('archive');
      browser.screen.select('archive');
      expect(tablet.screen.command('v_lights', 0), isNull);
      expect((await archive(tablet, 'stop'))['recording'], false);
      final ledger = await archive(browser, 'index');
      expect(ledger.containsKey('history'), false);
      expect(ledger.containsKey('revision'), true);
      expect(ledger.containsKey('total'), true);
      final record = (ledger['ids'] as List).single;
      final args = {'id': record};
      final replay = await archive(browser, 'open', args);
      expect(replay['history'], isNotEmpty);
      if (const bool.fromEnvironment('VEGA_STATION_BENCH')) {
        final samples = <int>[];
        for (int i = 0; i < 22; i++) {
          final watch = Stopwatch()..start();
          expect((await archive(tablet, 'open', args))['id'], record);
          if (i >= 2) samples.add(watch.elapsedMicroseconds);
        }
        samples.sort();
        stdout.writeln(
          'BENCH TLS open n=20 p50=${samples[9]}us p95=${samples[18]}us',
        );
      }
      expect(replay, await archive(tablet, 'open', args));
      expect(replay['stats'].containsKey('uec'), true);
      local.visibility(true);
      await until(() => local.screen.actions.isNotEmpty);
      expect(
        (await archive(local, 'open', args))['stats'].containsKey('uec'),
        true,
      );
      expect(replay, await archive(local, 'open', args));
      expect(replay, await archive(phone, 'open', args));
      await expectLater(
        archive(tablet, 'trim', {'keep': 0}),
        throwsA(isA<LinkError>()),
      );
      final purge = {
        'keep': 0,
        'confirmed': true,
        'revision': (await archive(tablet, 'index'))['revision'],
      };
      expect((await archive(browser, 'index'))['ids'], [record]);
      await expectLater(
        archive(browser, 'trim', {'keep': 0, 'confirmed': true}),
        throwsA(isA<LinkError>()),
      );
      await expectLater(
        archive(browser, 'trim', {...purge, 'keep': 3}),
        throwsA(isA<LinkError>()),
      );
      expect((await archive(local, 'start'))['recording'], true);
      // A stale purge must not even stop another screen's new writer.
      await expectLater(
        archive(browser, 'trim', purge),
        throwsA(isA<LinkError>()),
      );
      final updated = await archive(browser, 'index');
      expect(updated['recording'], true);
      expect(updated['ids'], hasLength(2));
      expect(
        (await archive(browser, 'trim', {
          ...purge,
          'revision': updated['revision'],
        }))['recording'],
        false,
      );
      expect((await archive(browser, 'index'))['ids'], isEmpty);
      await expectLater(
        archive(local, 'open', args),
        throwsA(isA<LinkError>()),
      );
      tablet.screen.select('deck');
      await browser.disconnect();
      local.visibility(true);
      await until(() => local.screen.actions.isNotEmpty);
      final priorStream = tablet.screen.command('v_lights', 0)!;
      tablet.visibility(false);
      tablet.visibility(true);
      await until(() => tablet.screen.frame.number('speed') != null);
      expect((await tablet.remote!.sendAction(priorStream))['status'], isNull);
      final revoked = tablet.screen.command('v_lights', 0)!;
      await local.manage('remove', id);
      await expectLater(
        tablet.remote!.sendAction(revoked),
        throwsA(isA<LinkError>()),
      );
      await until(() => tablet.remote!.ended);
      expect(tablet.screen.frame.state, isEmpty);
      expect(phone.screen.frame.number('speed'), isNotNull);
      await expectLater(archive(tablet, 'current'), throwsA(isA<LinkError>()));
      expect((await archive(phone, 'current'))['history'], isNotEmpty);
      expect(phone.screen.actions, isNotEmpty);
      await local.manage('details');
      expect(local.sharing!['devices'], hasLength(1));
      mock.stdin.writeln('counts');
      expect(await output.moveNext(), isTrue);
      expect(output.current, matches(r'^1 \d+ 2$'));
      local.screen.select('deck');
      await local.screen.trigger('v_lights', 0, local.screen.deckRevision);
      expect(local.screen.receipt, contains('已受理'));
      mock.stdin.writeln('counts');
      expect(await output.moveNext(), isTrue);
      expect(output.current, matches(r'^1 \d+ 3$'));
      // Explicit host exit, not a clean client leave. Check the still-paired
      // screen clears its current readings and permission even after EOF.
      local.visibility(false);
      await pipe.quit();
      await until(
        () =>
            phone.screen.frame.state.isEmpty &&
            phone.screen.history == 'unavailable',
      );
      await expectLater(archive(phone, 'current'), throwsA(isA<LinkError>()));
      expect(phone.screen.actions, isEmpty);
      await expectLater(
        Socket.connect('127.0.0.1', Uri.parse(origin).port),
        throwsA(isA<SocketException>()),
      );
    },
    skip:
        Platform.isWindows ||
            !File(binary).existsSync() ||
            !File(fixture).existsSync()
        ? 'Build vega-host + desktop_fixture on a Unix runner with isolated HOME first'
        : false,
  );
}
