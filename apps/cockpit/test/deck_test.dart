// Cockpit dock: synthetic telemetry and the production Panel.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cockpit/deck.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:cockpit/skyline.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _ping = 'v_invoke_ping';
const _lights = 'v_lights';
const _gear = 'v_toggle_landing_system';
const _coupled = 'v_ifcs_vector_decoupling_toggle';

Json _action(
  String name, {
  String category = 'spaceship_general',
  bool holdable = false,
}) => <String, dynamic>{
  'action_name': name,
  'category': category,
  'holdable': holdable,
};

final _sampleActions = <Json>[
  _action(_gear, category: 'spaceship_movement'),
  _action(_lights, category: 'lights_controller'),
  _action('v_light_amplification_toggle', category: 'spaceship_movement'),
  _action(_ping, category: 'spaceship_scanning', holdable: true),
  _action(_coupled, category: 'spaceship_movement'),
  _action('v_ifcs_speed_limiter_toggle', category: 'spaceship_movement'),
  _action('v_ifcs_toggle_gforce_safety', category: 'spaceship_movement'),
  _action('v_toggle_all_doors', category: 'spaceship_general'),
  _action('v_power_toggle_thrusters', category: 'spaceship_power'),
  _action('v_power_toggle_weapons', category: 'spaceship_power'),
  _action('v_power_toggle_shields', category: 'spaceship_power'),
  _action('v_eject', category: 'seat_general'),
];

const _switches = <String, dynamic>{
  'gear': false,
  'doors': false,
  'lock': true,
  'lights': false,
  'cruise': false,
  'coupled': true,
  'night': false,
  'gsafe': true,
  'limit': true,
};
const _power = <String, dynamic>{
  'powerplants': true,
  'engines': true,
  'weapons': true,
  'coolers': true,
  'life_support': true,
  'gravity_generators': true,
  'sensors': true,
  'shield_generators': true,
  'shield_emitters': true,
};

Json _packet({
  String deckState = 'ready',
  List<Json>? actions,
  int epoch = 1,
  String? ticket = 'test',
  String key = 'Test',
  Map<String, dynamic>? switches,
  Map<String, dynamic>? power,
  Map<String, dynamic> extra = const {},
  int time = 1000,
  bool seated = true,
  bool pilot = true,
}) => <String, dynamic>{
  'status': 'connected',
  'state': <String, dynamic>{
    'seated': seated,
    'pilot': pilot,
    'key': key,
    'ship': '游隼 07',
    'mode': 'SCM',
    'time': time,
    'switches': {..._switches, ...?switches},
    'power': {..._power, ...?power},
    ...extra,
  },
  'deck': <String, dynamic>{
    'epoch': epoch,
    'state': deckState,
    'ticket': ?ticket,
    'actions': actions ?? _sampleActions,
  },
};

ScreenModel _model({
  Future<Json> Function(Json)? send,
  List<Json>? actions,
  String deckState = 'ready',
  int epoch = 1,
  String key = 'Test',
  Map<String, dynamic>? switches,
  Map<String, dynamic>? power,
  bool motion = false,
}) {
  final model = ScreenModel()
    ..ambient = false
    ..setMotion(motion);
  model.sendAction =
      send ?? (Json command) async => <String, dynamic>{'status': 1};
  model.receive(
    _packet(
      actions: actions ?? _sampleActions,
      deckState: deckState,
      epoch: epoch,
      key: key,
      switches: switches,
      power: power,
    ),
  );
  model.select('flight');
  return model;
}

Future<void> _pump(
  WidgetTester tester,
  ScreenModel model, {
  Size size = const Size(1280, 760),
  DeckOrderStore? store,
  bool remote = true,
  Key? panelKey,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: cockpitTheme(),
      home: Panel(
        key: panelKey,
        model: model,
        remote: remote,
        onSettings: () {},
        deckStore: store ?? MemoryDeckOrderStore(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _card(String name) => find.byKey(Key('deck-card-$name'));
Finder _hold(String name) => find.byKey(Key('deck-hold-$name'));
Finder _cardText(String name, String text) =>
    find.descendant(of: _card(name), matching: find.text(text));
Finder _receiptText() => find.byKey(const Key('deck-receipt-title'));
String _receipt(WidgetTester tester) =>
    tester.widget<Text>(_receiptText()).data!;
Finder _inDialog(Finder matching) => find.descendant(
  of: find.byKey(const Key('deck-confirm')),
  matching: matching,
);

void main() {
  if (kIsWeb) {
    // flutter test -p chrome serves test/, not the packaged assets. Supply
    // the actual generated asset (see README), not a test action catalog.
    TestWidgetsFlutterBinding.ensureInitialized();
    setUpAll(() async {
      const catalog = String.fromEnvironment('VEGA_TEST_CATALOG');
      if (catalog.isEmpty) {
        fail('Pass assets/catalog.json as VEGA_TEST_CATALOG (README)');
      }
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        final key = utf8.decode(
          message!.buffer.asUint8List(
            message.offsetInBytes,
            message.lengthInBytes,
          ),
        );
        return key == 'assets/catalog.json'
            ? ByteData.sublistView(base64Decode(catalog))
            : null;
      });
      try {
        await DeckCatalog.load();
      } finally {
        messenger.setMockMessageHandler('flutter/assets', null);
      }
    });
  }
  testWidgets(
    'single tap is one ticket command; receipt, pending and telemetry stay separate',
    (tester) async {
      final calls = <Json>[];
      final reply = Completer<Json>();
      final model = _model(
        send: (Json c) {
          calls.add(c);
          return reply.future;
        },
      );
      await _pump(tester, model);

      await tester.tap(_card(_lights));
      await tester.pump();
      expect(calls, [
        {'ticket': 'test', 'name': _lights, 'hold': 0},
      ]);
      expect(model.pending, isTrue);
      expect(_receipt(tester), '处理中');
      expect(find.text('外部灯光 · 单次'), findsOneWidget);
      expect(_cardText(_lights, '关闭'), findsOneWidget);
      expect(_cardText(_lights, '开启'), findsNothing);

      // A second gesture while in flight is neither queued nor sent.
      await tester.tap(_card(_lights), warnIfMissed: false);
      await tester.pump();
      expect(calls, hasLength(1));

      reply.complete(<String, dynamic>{'status': 1});
      await tester.pumpAndSettle();
      expect(model.pending, isFalse);
      expect(_receipt(tester), '请求已受理 · 以遥测为准');
      expect(find.text('外部灯光 · 单次'), findsOneWidget);
      expect(_cardText(_lights, '关闭'), findsOneWidget);

      // Only a new telemetry frame changes the key face and feedback.
      model.receive(
        _packet(switches: <String, dynamic>{'lights': true}, time: 1050),
      );
      await tester.pump();
      expect(_cardText(_lights, '开启'), findsOneWidget);
      expect(_receipt(tester), '请求已受理 · 以遥测为准');
      expect(calls, hasLength(1));
    },
  );

  testWidgets(
    'limited or rejected receipt never mutates keys or retries automatically',
    (tester) async {
      final calls = <Json>[];
      final model = _model(
        send: (Json c) async {
          calls.add(c);
          return <String, dynamic>{'status': 4};
        },
      );
      await _pump(tester, model);
      await tester.tap(_card(_lights));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      expect(_receipt(tester), '已限频 · 请稍后手动操作');
      expect(find.text('外部灯光 · 单次'), findsOneWidget);
      expect(_cardText(_lights, '关闭'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(calls, hasLength(1));
      // A deliberate second click is allowed; no automatic retry happened.
      // Tickets are one-shot; the host refreshes them with the next frame.
      model.receive(_packet(time: 1060));
      await tester.pump();
      await tester.tap(_card(_lights));
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
    },
  );

  testWidgets(
    'unknown ids confirm with raw ID, category and hold; cancel and revision change send nothing',
    (tester) async {
      final calls = <Json>[];
      final model = _model(
        actions: [
          _action('custom_beam', category: 'spaceship_custom', holdable: true),
          _action(_lights, category: 'lights_controller'),
          _action('v_self_destruct', category: 'seat_general', holdable: true),
        ],
        send: (Json c) async {
          calls.add(c);
          return <String, dynamic>{'status': 1};
        },
      );
      await _pump(tester, model);

      expect(_cardText('custom_beam', 'custom_beam'), findsOneWidget);
      expect(_cardText('custom_beam', '需核对'), findsOneWidget);
      expect(_hold('custom_beam'), findsOneWidget);
      // Dangerous ids stay locked even when marked holdable.
      expect(_card('v_self_destruct'), findsNothing);
      expect(_hold('v_self_destruct'), findsNothing);
      await tester.pump();
      expect(find.byKey(const Key('deck-confirm')), findsNothing);
      expect(calls, isEmpty);

      await tester.tap(_card('custom_beam'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deck-confirm')), findsOneWidget);
      expect(_inDialog(find.text('custom_beam')), findsOneWidget);
      expect(_inDialog(find.text('spaceship_custom')), findsOneWidget);
      expect(_inDialog(find.text('单次')), findsOneWidget);
      await tester.tap(find.byKey(const Key('deck-confirm-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deck-confirm')), findsNothing);
      expect(calls, isEmpty);

      // Confirm a single tap.
      await tester.tap(_card('custom_beam'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deck-confirm-send')));
      await tester.pumpAndSettle();
      expect(calls, [
        {'ticket': 'test', 'name': 'custom_beam', 'hold': 0},
      ]);

      // The separate hold target also asks for confirmation, with hold shown.
      calls.clear();
      model.receive(
        _packet(
          actions: [
            _action(
              'custom_beam',
              category: 'spaceship_custom',
              holdable: true,
            ),
            _action(_lights, category: 'lights_controller'),
            _action(
              'v_self_destruct',
              category: 'seat_general',
              holdable: true,
            ),
          ],
          time: 1100,
        ),
      );
      await tester.pump();
      final gesture = await tester.startGesture(
        tester.getCenter(_hold('custom_beam')),
      );
      await tester.pump(const Duration(milliseconds: 900));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.byKey(const Key('deck-confirm')), findsOneWidget);
      expect(_inDialog(find.text('custom_beam')), findsOneWidget);
      expect(_inDialog(find.text('spaceship_custom')), findsOneWidget);
      expect(_inDialog(find.text('保持 0.8 秒')), findsOneWidget);
      await tester.tap(find.byKey(const Key('deck-confirm-send')));
      await tester.pumpAndSettle();
      expect(calls, [
        {'ticket': 'test', 'name': 'custom_beam', 'hold': 800},
      ]);

      // A changed roster/epoch closes an obsolete dialog without sending.
      calls.clear();
      model.receive(_packet(actions: model.actions));
      await tester.pump();
      await tester.tap(_card('custom_beam'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deck-confirm')), findsOneWidget);
      model.receive(
        _packet(
          epoch: 2,
          actions: [
            _action(
              'custom_beam',
              category: 'spaceship_custom',
              holdable: true,
            ),
            _action(_lights, category: 'lights_controller'),
            _action(
              'v_self_destruct',
              category: 'seat_general',
              holdable: true,
            ),
          ],
          time: 1200,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deck-confirm')), findsNothing);
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    '0.8s hold arms on the separate target and only a deliberate release submits',
    (tester) async {
      final calls = <Json>[];
      final model = _model(
        send: (Json c) async {
          calls.add(c);
          return <String, dynamic>{'status': 1};
        },
      );
      await _pump(tester, model);

      // The face is still the single-tap action.
      await tester.tap(_card(_ping));
      await tester.pumpAndSettle();
      expect(calls, [
        {'ticket': 'test', 'name': _ping, 'hold': 0},
      ]);
      calls.clear();
      model.receive(_packet(time: 1100));
      await tester.pump();

      final hold = _hold(_ping);
      final idle = find.descendant(of: hold, matching: find.text('按住'));
      final armed = find.descendant(of: hold, matching: find.text('松开'));
      expect(idle, findsOneWidget);

      // Hold past the threshold: only the prompt changes; no timer activation.
      final gesture = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 450));
      expect(armed, findsNothing);
      expect(calls, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(armed, findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(calls, isEmpty);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(calls, [
        {'ticket': 'test', 'name': _ping, 'hold': 800},
      ]);
      expect(idle, findsOneWidget);

      model.receive(_packet(time: 1200));
      await tester.pump();
      // Early release, movement, pointer cancel and lifecycle loss all cancel.
      calls.clear();
      var g = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 200));
      await g.up();
      await tester.pump();
      expect(calls, isEmpty);

      g = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 200));
      await g.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 900));
      expect(armed, findsNothing);
      await g.up();
      await tester.pump();
      expect(calls, isEmpty);

      g = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 900));
      expect(armed, findsOneWidget);
      await g.cancel();
      await tester.pump();
      expect(idle, findsOneWidget);
      expect(calls, isEmpty);

      g = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 900));
      expect(armed, findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(idle, findsOneWidget);
      await g.up();
      await tester.pump();
      expect(calls, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      // A changed roster/revision cancels an armed hold; releasing sends nothing.
      g = await tester.startGesture(tester.getCenter(hold));
      await tester.pump(const Duration(milliseconds: 900));
      expect(armed, findsOneWidget);
      model.receive(_packet(epoch: 2, time: 1500));
      await tester.pump();
      expect(idle, findsOneWidget);
      await g.up();
      await tester.pump();
      expect(calls, isEmpty);

      // A held key never activates or arms any action target repeatedly.
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(calls, isEmpty);
    },
  );

  testWidgets('one keyboard or accessible activation needs no pointer down', (
    tester,
  ) async {
    final calls = <Json>[];
    final model = _model(
      send: (request) async {
        calls.add(request);
        return {'status': 1};
      },
    );
    await _pump(tester, model);
    final face = find
        .descendant(of: _card(_lights), matching: find.byType(GestureDetector))
        .first;
    Focus.of(tester.element(face)).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(calls.length, 1);
    model.receive(_packet(ticket: 'next'));
    await tester.pump();
    final node = tester.getSemantics(_cardText(_lights, '外部灯光'));
    node.owner!.performAction(node.id, ui.SemanticsAction.tap);
    await tester.pump();
    expect(calls.map((c) => c['name']), [_lights, _lights]);
  });

  testWidgets(
    'keyboard hold is a separate tab stop, release only, focus loss cancels',
    (tester) async {
      final calls = <Json>[];
      final reply = Completer<Json>();
      final model = _model(
        send: (request) {
          calls.add(request);
          return reply.future;
        },
      );
      await _pump(tester, model);
      expect(_cardText(_ping, '点按一次'), findsOneWidget);
      Future<void> focusHold() async {
        final face = find
            .descendant(
              of: _card(_ping),
              matching: find.byType(GestureDetector),
            )
            .first;
        Focus.of(tester.element(face)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(Focus.of(tester.element(_hold(_ping))).hasPrimaryFocus, isTrue);
      }

      await focusHold();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(calls, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.pump(const Duration(milliseconds: 850));
      expect(find.text('松开'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      expect(calls, isEmpty);
      await focusHold();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 810));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 1));
      expect(calls, isEmpty);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(calls, [
        {'ticket': 'test', 'name': _ping, 'hold': 800},
      ]);
      expect(find.text('扫描脉冲 · 保持 0.8 秒'), findsOneWidget);
      expect(_receipt(tester), '处理中');
      reply.complete({'status': 4});
      await tester.pumpAndSettle();
      expect(find.text('扫描脉冲 · 保持 0.8 秒'), findsOneWidget);
      expect(_receipt(tester), contains('已限频'));
    },
  );

  testWidgets(
    'screen reader explicitly confirms hold, cancellation and new seat invalidate it',
    (tester) async {
      final calls = <Json>[];
      final model = _model(
        send: (command) async {
          calls.add(command);
          return {'status': 1};
        },
      );
      await _pump(tester, model);
      Future<void> requestHold() async {
        final node = tester.getSemantics(_hold(_ping));
        expect(node.label, contains('扫描脉冲'));
        node.owner!.performAction(node.id, ui.SemanticsAction.tap);
        await tester.pumpAndSettle();
        expect(_inDialog(find.text('保持 0.8 秒')), findsOneWidget);
        expect(_inDialog(find.textContaining('扫描脉冲')), findsOneWidget);
        expect(calls, isEmpty);
      }

      await requestHold();
      await tester.tap(find.byKey(const Key('deck-confirm-cancel')));
      await tester.pumpAndSettle();
      await requestHold();
      model.receive(_packet(epoch: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deck-confirm')), findsNothing);
      await requestHold();
      await tester.tap(find.byKey(const Key('deck-confirm-send')));
      await tester.pumpAndSettle();
      expect(calls, [
        {'ticket': 'test', 'name': _ping, 'hold': 800},
      ]);
    },
  );
  testWidgets('pointer down on an outdated seat cannot trigger after release', (
    tester,
  ) async {
    final calls = <Json>[];
    final model = _model(
      send: (Json c) async {
        calls.add(c);
        return <String, dynamic>{'status': 1};
      },
    );
    await _pump(tester, model);
    final gesture = await tester.startGesture(tester.getCenter(_card(_lights)));
    await tester.pump();
    // Roster/seat epoch changes between pointer down and pointer up.
    model.receive(_packet(epoch: 2, key: 'Other', time: 1050));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(calls, isEmpty);

    // A fresh pointer down on the new seat works normally.
    await tester.tap(_card(_lights));
    await tester.pumpAndSettle();
    expect(calls, [
      {'ticket': 'test', 'name': _lights, 'hold': 0},
    ]);
  });

  Finder choice(String name) => find.byKey(Key('deck-choice-$name'));
  Future<void> press(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'pick 1–8 live actions in order, persist by ship, never send in editor',
    (tester) async {
      final store = MemoryDeckOrderStore();
      final model = _model(
        send: (_) => fail('selecting a key is not a gesture'),
      );
      await _pump(tester, model, store: store);
      expect(find.byTooltip('自定义状态栏'), findsNothing);
      expect(_card('v_eject'), findsNothing);
      final edit = find.byTooltip('自定义操控台');
      final save = find.widgetWithText(FilledButton, '保存布局');
      await press(tester, edit);
      final search = find.byKey(const Key('deck-search'));
      await tester.enterText(search, 'v_power_toggle_thrusters');
      await tester.pumpAndSettle();
      expect(
        tester.widget<ListTile>(choice('v_power_toggle_thrusters')).enabled,
        isFalse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      expect(model.station, 'flight');
      await press(tester, find.text('清空'));
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await press(tester, choice('v_power_toggle_thrusters'));
      await tester.enterText(search, '外部灯光');
      await tester.pumpAndSettle();
      await press(tester, choice(_lights));
      await press(tester, save);
      expect(_card(_gear), findsNothing);
      expect(await store.read('Test'), ['v_power_toggle_thrusters', _lights]);
      expect(
        tester.getCenter(_card(_lights)).dx,
        greaterThan(tester.getCenter(_card('v_power_toggle_thrusters')).dx),
      );
      model.receive(_packet(key: 'B', epoch: 2));
      await tester.pumpAndSettle();
      expect(_card(_gear), findsOneWidget);
      await press(tester, edit);
      model.receive(
        _packet(epoch: 3, actions: [_action(_lights), _action(_gear)]),
      );
      await tester.pumpAndSettle();
      expect(save, findsNothing);
      expect(_card(_gear), findsNothing);
      expect(_cardText('v_power_toggle_thrusters', '不可用'), findsOneWidget);
      await press(tester, _card('v_power_toggle_thrusters'));
      model.select('combat');
      await tester.pumpAndSettle();
      model.select('flight');
      await tester.pumpAndSettle();
      expect(_card(_gear), findsNothing);
      expect(_card(_lights), findsOneWidget);
    },
  );

  ScreenModel silentDeck() {
    final calls = <Json>[];
    // trigger() handles transport exceptions, so assert outside that catch.
    addTearDown(() => expect(calls, isEmpty));
    return _model(
      send: (command) async {
        calls.add(command);
        return {'status': 1};
      },
    );
  }

  final toCommon = find.byTooltip('切换到通用方案');
  final toShip = find.byTooltip('切换到本船方案');

  testWidgets('common layout spans ships without overwriting ship favorites', (
    tester,
  ) async {
    final store = MemoryDeckOrderStore();
    await store.write('Test', [_lights]);
    await store.write('B', [_gear]);
    final model = silentDeck();
    await _pump(tester, model, store: store);
    expect(_card(_gear), findsNothing);
    await press(tester, toCommon);
    final edit = find.byTooltip('自定义操控台');
    await press(tester, edit);
    expect(find.textContaining('通用方案'), findsWidgets);
    await press(tester, find.text('清空'));
    await press(tester, choice(_ping));
    await press(tester, choice(_lights));
    await press(tester, find.text('保存布局'));
    expect(_card(_gear), findsNothing);
    expect(
      tester.getCenter(_card(_ping)).dx,
      lessThan(tester.getCenter(_card(_lights)).dx),
    );
    model.receive(
      _packet(key: 'B', epoch: 2, actions: [_action(_gear), _action(_lights)]),
    );
    await tester.pumpAndSettle();
    expect(_cardText(_ping, '不可用'), findsOneWidget);
    await press(tester, _card(_ping));
    await press(tester, toShip);
    expect(_card(_gear), findsOneWidget);
    expect(_card(_lights), findsNothing);
    await press(tester, toCommon);
    model.select('combat');
    await tester.pumpAndSettle();
    model.select('flight');
    await tester.pumpAndSettle();
    expect(_cardText(_ping, '不可用'), findsOneWidget);
    expect(_card(_gear), findsNothing);
    await press(tester, edit);
    model.receive(_packet(key: 'Test', epoch: 3));
    await tester.pumpAndSettle();
    expect(find.text('保存布局'), findsNothing);
    await press(tester, toShip);
    expect(_card(_lights), findsOneWidget);
    expect(_card(_ping), findsNothing);
    expect(await store.read('Test'), [_lights]);
    expect(await store.read('B'), [_gear]);
  });

  testWidgets('keyboard switches layouts locally, but not during a request', (
    tester,
  ) async {
    final reply = Completer<Json>();
    final calls = <Json>[];
    final model = _model(
      send: (command) {
        calls.add(command);
        return reply.future;
      },
    );
    await _pump(tester, model, size: const Size(390, 844));
    final focus = Focus.of(tester.element(find.text('本船')));
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(toShip.hitTestable(), findsOneWidget);
    expect(calls, isEmpty);
    await press(tester, _card(_gear));
    expect(calls, hasLength(1));
    await press(tester, toShip);
    expect(toShip, findsOneWidget);
    reply.complete({'status': 1});
    await tester.pumpAndSettle();
    await press(tester, toShip);
    expect(toCommon, findsOneWidget);
    expect(calls, hasLength(1));
  });

  testWidgets('switch disarms held and pressed keys and resets narrow pages', (
    tester,
  ) async {
    final model = silentDeck();
    await _pump(tester, model);
    final hold = await tester.startGesture(tester.getCenter(_hold(_ping)));
    await tester.pump(const Duration(milliseconds: 850));
    expect(find.text('松开'), findsOneWidget);
    await press(tester, toCommon);
    await hold.up();
    await tester.pumpAndSettle();
    expect(find.text('松开'), findsNothing);
    final down = await tester.startGesture(tester.getCenter(_card(_lights)));
    await press(tester, toShip);
    await down.up();
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    final oldKey = await tester.startGesture(tester.getCenter(_card(_gear)));
    await press(tester, find.byKey(const Key('deck-next')));
    expect(_card(_gear), findsNothing);
    await oldKey.up();
    await tester.pumpAndSettle();
    await press(tester, toCommon);
    expect(_card(_gear).hitTestable(), findsOneWidget);
    expect(toShip.hitTestable(), findsOneWidget);
  });

  testWidgets(
    'editing cancels a hold and search survives keyboard and split resizing',
    (tester) async {
      final model = _model(send: (_) => fail('editing sent a command'));
      await _pump(tester, model, size: const Size(800, 720));
      final g = await tester.startGesture(tester.getCenter(_hold(_ping)));
      await tester.pump(const Duration(milliseconds: 850));
      await press(tester, find.byTooltip('自定义操控台'));
      await g.up();
      final search = find.byKey(const Key('deck-search'));
      await tester.enterText(search, '灯光');
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      for (final size in [
        const Size(507, 694),
        const Size(390, 570),
        const Size(800, 720),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(search).focusNode?.hasFocus ??
              tester.testTextInput.isVisible,
          isTrue,
        );
        expect(choice(_lights), findsOneWidget);
      }
      tester.view.resetViewInsets();
      await press(tester, find.text('取消'));
      expect(model.pending, isFalse);
    },
  );

  testWidgets(
    'failed preference write is visible, cancel leaves the dock alone',
    (tester) async {
      final model = _model();
      await _pump(tester, model, store: _FailingDeckStore());
      final edit = find.byTooltip('自定义操控台');
      await press(tester, edit);
      await press(tester, choice(_lights));
      await press(tester, find.text('取消'));
      expect(_card(_lights), findsOneWidget);
      await press(tester, edit);
      await press(tester, choice(_lights));
      await press(tester, find.text('保存布局'));
      final error = find.byKey(const Key('deck-order-error'));
      expect(error, findsOneWidget);
      expect(_card(_lights), findsNothing);
      await press(tester, toCommon);
      expect(error, findsNothing);
      expect(_card(_lights), findsOneWidget);
      await press(tester, toShip);
      expect(error, findsOneWidget);
      expect(_card(_lights), findsNothing);
    },
  );

  testWidgets(
    'readonly, loading, error, empty, stale and nonpilot states do not send',
    (tester) async {
      final model = _model(send: (_) => fail('unexpected action'));
      await _pump(tester, model);
      for (final (state, hint) in [
        ('readonly', '等待游戏提供操控信息'),
        ('loading', '正在核对动作'),
        ('failed', '清单读取失败'),
        ('empty', '没有可用动作'),
        ('locked', '操控已锁定'),
      ]) {
        model.receive(_packet(deckState: state));
        await tester.pumpAndSettle();
        expect(find.textContaining(hint), findsOneWidget);
        expect(_card(_gear), findsNothing);
        expect(model.command(_gear, 0), isNull);
      }
      model.receive(_packet(pilot: false));
      await tester.pumpAndSettle();
      expect(_card(_gear), findsNothing);
      model.receive(_packet());
      await tester.pumpAndSettle();
      await press(tester, find.byTooltip('自定义操控台'));
      model.clear('断流');
      await tester.pumpAndSettle();
      expect(find.text('保存布局'), findsNothing);
      expect(_card(_gear), findsNothing);
    },
  );

  for (final size in [
    const Size(320, 568),
    const Size(390, 844),
    const Size(800, 680),
    const Size(1180, 820),
    const Size(1440, 900),
  ]) {
    testWidgets('anchored dock and receipt, paging is display-only at $size', (
      tester,
    ) async {
      final calls = <Json>[];
      final model = _model(
        send: (c) async {
          calls.add(c);
          return {'status': 7};
        },
      );
      await _pump(tester, model, size: size);
      final next = find.byKey(const Key('deck-next'));
      final y = tester.getCenter(_card(_gear)).dy;
      await tester.drag(
        find.byKey(const Key('flight-systems')),
        const Offset(0, -300),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(_card(_gear)).dy, y);
      for (var i = 0; i < 8 && _card(_ping).evaluate().isEmpty; i++) {
        await press(tester, next);
      }
      expect(_card(_ping).hitTestable(), findsOneWidget);
      expect(
        tester.getSize(_hold(_ping)).shortestSide,
        greaterThanOrEqualTo(48),
      );
      expect(calls, isEmpty);
      await press(tester, _card(_ping));
      expect(calls, hasLength(1));
      expect(_receiptText().hitTestable(), findsOneWidget);
      expect(_receipt(tester), contains('游戏已阻止'));
      expect(tester.getCenter(_card(_ping)).dy, y);
      await press(tester, find.byTooltip('自定义操控台'));
      await tester.enterText(find.byType(TextField), 'xx-not-found');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的动作'), findsOneWidget);
      await press(tester, find.text('取消'));
      expect(calls, hasLength(1));
    });
  }
}

class _FailingDeckStore implements DeckOrderStore {
  @override
  Future<List<String>?> read(String key) async => null;

  @override
  Future<bool> write(String key, List<String> order) async => false;
}
