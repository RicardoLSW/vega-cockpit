// Separate debug-only entry point for an empty iOS simulator, never lib/main.dart.
// macOS runs the test; the simulator runs the production UI and TLS transport.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cockpit/main.dart' show MainApp;
import 'package:cockpit/model.dart';
import 'package:cockpit/remote.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'link_test.dart' show startLoopback;

const _app = 'local.vega.cockpit';
const _limit = Duration(seconds: 15);

void main() async {
  if (Platform.isIOS) {
    if (kDebugMode) await _simulator();
    return;
  }
  test(
    'iOS Runner: trusted pairing, 01–09, resume, revoke and host exit',
    () async {
      const id = String.fromEnvironment('VEGA_SIMULATOR');
      if (!Platform.isMacOS || !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)) {
        fail('Set VEGA_SIMULATOR to a dedicated booted iOS simulator UUID');
      }
      final (:local, :pipe, :origin, :ca, :mock, :output) =
          await startLoopback();
      await local.screen.archive!({'mode': 'start'});
      local.visibility(false);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final rng = Random.secure();
      final nonce = base64Url.encode(
        List.generate(24, (_) => rng.nextInt(256)),
      );
      Future<String> sim(List<String> args) async {
        final result = await Process.run('xcrun', ['simctl', ...args]);
        if (result.exitCode != 0) fail('simctl ${args.first} failed');
        return (result.stdout as String).trim();
      }

      // Dart does not expose the iOS launch environment. Pass only a one-use
      // address and nonce via the dedicated simulator's private temp directory.
      final container = await sim(['get_app_container', id, _app, 'data']);
      final handoff = File('$container/tmp/vega-simulator.json');
      await handoff.create(exclusive: true);
      addTearDown(() async {
        if (await handoff.exists()) await handoff.delete();
      });
      await handoff.writeAsString(
        jsonEncode({'port': server.port, 'nonce': nonce}),
      );
      await sim(['launch', id, _app]);
      addTearDown(
        () => Process.run('xcrun', ['simctl', 'terminate', id, _app]),
      );
      final channel = await server.first.timeout(
        _limit,
        onTimeout: () => fail('No simulator connection'),
      );
      addTearDown(channel.destroy);
      final messages = _lines(channel);
      Future<String> next() async {
        if (!await messages.moveNext().timeout(_limit)) {
          fail('Simulator disconnected');
        }
        return messages.current;
      }

      if (await next() != nonce) fail('Wrong simulator');
      final report = local.sharing!;
      channel.writeln(
        jsonEncode({
          'origin': origin,
          'root': base64.encode(ca),
          'fingerprint': report['fingerprint'],
          'invite': report['invite']['code'],
        }),
      );
      final proof = await next();
      if (proof.startsWith('failed')) fail(proof);
      await local.manage('details');
      final devices = local.sharing!['devices'] as List;
      if (devices.length != 1 || devices.single['proof'] != proof) {
        fail('Pairing failed or code mismatch');
      }
      final device = devices.single['id'] as String;
      await local.manage('grant', device, 'flight');
      Future<void> checkpoint(String name) async {
        expect(await next(), name);
        if (const bool.fromEnvironment('VEGA_R5_PROOF')) {
          Directory('build/ios-evidence').createSync(recursive: true);
          await sim(['io', id, 'screenshot', 'build/ios-evidence/$name.png']);
        }
        channel.writeln('continue');
      }

      await checkpoint('flight');
      await checkpoint('receipt');
      expect(await next(), 'switch');
      await sim(['launch', id, 'com.apple.Preferences']);
      expect(await next(), 'inactive');
      await sim(['launch', id, _app]);
      expect(await next(), 'history-request');
      await local.manage('history_view', device);
      await checkpoint('replay');
      await local.manage('history_revoke', device);
      expect(await next(), 'revoked');
      mock.stdin.writeln('counts');
      expect(await output.moveNext(), isTrue);
      expect(output.current, matches(r'^1 \d+ 1$'));
      await pipe.quit();
      expect(await next(), 'cleared');
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}

StreamIterator<String> _lines(Socket socket) => StreamIterator(
  socket
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter()),
);

Future<void> _simulator() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final ui = LiveWidgetController(binding);
  final link = Session();
  final m = link.screen..setMotion(false);
  final handoff = File('${Directory.systemTemp.path}/vega-simulator.json');
  if (!await handoff.exists()) return;
  final address = jsonDecode(await handoff.readAsString());
  await handoff.delete();
  final channel = await Socket.connect(
    InternetAddress.loopbackIPv4,
    address['port'],
  );
  final messages = _lines(channel);
  channel.writeln(address['nonce']);
  var stage = 'bootstrap';
  void check(bool ok) {
    if (!ok) throw StateError(stage);
  }

  Future<void> wait(bool Function() ready) async {
    final clock = Stopwatch()..start();
    while (!ready()) {
      check(clock.elapsed < const Duration(seconds: 10));
      await ui.pump(const Duration(milliseconds: 50));
    }
    await ui.pump();
  }

  Future<void> tap(String label) async {
    stage = label;
    final matches = find.text(label);
    await wait(() => matches.evaluate().isNotEmpty);
    final target = matches.first;
    await wait(() {
      final button = ui
          .element(target)
          .findAncestorWidgetOfExactType<TextButton>();
      return button == null || button.onPressed != null;
    });
    await ui.ensureVisible(target);
    await ui.pump();
    await ui.tap(target);
    await ui.pump();
  }

  Future<void> checkpoint(String name) async {
    await ui.pump(const Duration(milliseconds: 250));
    channel.writeln(name);
    check(await messages.moveNext().timeout(_limit));
  }

  try {
    check(await messages.moveNext().timeout(_limit));
    final config = jsonDecode(messages.current) as Json;
    final root = base64.decode(config['root']);
    check(displayOrigin(config['origin']).host == '127.0.0.1');
    check(
      sha256.convert(root).toString().toUpperCase() == config['fingerprint'],
    );
    String? renderError;
    FlutterError.onError = (details) =>
        renderError ??= '$stage ${details.exception.runtimeType}';
    runApp(MainApp(session: link));
    await wait(
      () => !link.busy && binding.lifecycleState == AppLifecycleState.resumed,
    );
    stage = 'trust';
    final untrusted = HttpClient(
      context: SecurityContext(withTrustedRoots: false),
    );
    try {
      await untrusted.getUrl(Uri.parse('${config['origin']}/api/v3/protocol'));
      check(false);
    } on HandshakeException {
      // The ephemeral root must not be trusted until imported.
    } finally {
      untrusted.close(force: true);
    }
    final view = binding.platformDispatcher.views.first;
    final tablet =
        view.physicalSize.shortestSide / view.devicePixelRatio >= 600;
    stage = 'pair';
    await link.pair(
      config['origin'],
      root,
      config['invite'],
      tablet ? 'tablet' : 'phone',
    );
    await wait(() => link.remote!.proof.isNotEmpty);
    check(m.frame.state.isEmpty && m.actions.isEmpty);
    channel.writeln(link.remote!.proof);
    stage = 'live';
    await wait(() => m.frame.number('speed') != null);
    final speed = m.frame.number('speed')!;
    await wait(() => (m.frame.number('speed') ?? -1) > speed);
    check(m.history == 'locked' && !m.frame.state.containsKey('uec'));
    await checkpoint('flight');
    for (final entry in stations.entries) {
      await ui.tap(find.text(entry.value).last);
      await ui.pump();
      check(m.station == entry.key);
    }
    await tap('操控台');
    stage = 'deck';
    final lights = find.byKey(const Key('deck-card-v_lights'));
    // Check availability *after* layout settles. A delayed frame can lock
    // the deck; never sleep between selecting a live key and its single tap.
    final label = find.descendant(of: lights, matching: find.text('外部灯光'));
    final deadline = Stopwatch()..start();
    do {
      check(deadline.elapsed < const Duration(seconds: 10));
      await ui.pump(const Duration(milliseconds: 50));
    } while (label.evaluate().isEmpty ||
        lights.hitTestable().evaluate().isEmpty ||
        m.command('v_lights', 0) == null);
    stage = 'tap';
    await ui.tap(lights);
    await ui.pump();
    stage = 'receipt';
    await wait(() => m.receipt.contains('已受理'));
    await checkpoint('receipt');
    stage = 'switch';
    final listener = AppLifecycleListener(
      onInactive: () {
        if (!link.visible &&
            m.frame.state.isEmpty &&
            m.actions.isEmpty &&
            m.history == 'unavailable') {
          channel.writeln('inactive');
        }
      },
    );
    final generation = m.historyGeneration;
    channel.writeln('switch');
    await wait(
      () =>
          m.historyGeneration != generation &&
          link.visible &&
          m.actions.isNotEmpty,
    );
    listener.dispose();
    check(m.receipt.isEmpty && m.history == 'locked');
    await tap('黑匣子');
    await tap('申请查看历史');
    await wait(() => m.history == 'requested');
    channel.writeln('history-request');
    await wait(() => m.history == 'view');
    await tap('查看存档');
    await tap('回放 1');
    await wait(() => find.text('返回实时').evaluate().isNotEmpty);
    await checkpoint('replay');
    await wait(() => m.history == 'revoked');
    check(find.text('返回实时').evaluate().isEmpty && m.actions.isNotEmpty);
    channel.writeln('revoked');
    await wait(() => m.frame.state.isEmpty && m.history == 'unavailable');
    check(m.actions.isEmpty && m.receipt.isEmpty);
    stage = 'render $renderError';
    check(renderError == null);
    channel.writeln('cleared');
  } catch (error) {
    channel.writeln('failed $stage ${error.runtimeType}');
  } finally {
    await channel.close();
  }
}
