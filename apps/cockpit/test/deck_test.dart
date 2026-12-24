// KKPA-588 · 07 操控台. Synthetic telemetry and the real shipped Panel only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cockpit/deck.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:cockpit/skyline.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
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
  model.select('deck');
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

Color? _indicator(WidgetTester tester, String name) {
  final box = tester.widget<Container>(find.byKey(Key('deck-indicator-$name')));
  final deco = box.decoration as BoxDecoration?;
  return deco?.color;
}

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
    'R5 07 renders the 12-action pad, live telemetry, hold target and locked danger',
    (tester) async {
      final calls = <Json>[];
      final model = _model(
        send: (Json c) async {
          calls.add(c);
          return <String, dynamic>{'status': 1};
        },
      );
      await _pump(tester, model);

      expect(find.text('07 / 操控台'), findsOneWidget);
      expect(find.text('全部分类'), findsOneWidget);
      expect(find.text('12 项'), findsOneWidget);
      expect(find.byKey(const Key('deck-search')), findsOneWidget);
      expect(find.text('搜索动作或 ID'), findsOneWidget);
      expect(find.text('调整顺序'), findsOneWidget);
      expect(find.text('动作回执'), findsOneWidget);
      expect(find.text('遥测反馈'), findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('等待手动操作'), findsOneWidget);
      expect(find.text('回执不代表状态改变 · 不自动重试'), findsOneWidget);
      expect(find.byTooltip('自定义状态栏'), findsOneWidget);

      for (final (name, label, state) in [
        (_gear, '起落架', '收起'),
        (_lights, '外部灯光', '关闭'),
        ('v_light_amplification_toggle', '夜视增强', '关闭'),
        (_coupled, '耦合模式', '开启'),
        ('v_ifcs_speed_limiter_toggle', '速度限制', '开启'),
        ('v_ifcs_toggle_gforce_safety', '过载保护', '开启'),
        ('v_toggle_all_doors', '舱门', '关闭'),
        ('v_power_toggle_thrusters', '引擎', '已供电'),
        ('v_power_toggle_weapons', '武器', '已供电'),
        ('v_power_toggle_shields', '护盾', '已供电'),
      ]) {
        expect(_cardText(name, label), findsOneWidget, reason: label);
        expect(
          _cardText(name, state),
          findsOneWidget,
          reason: '$label · $state',
        );
      }
      // Hold is a separate target, and only on raw holdable actions.
      expect(_cardText(_ping, '扫描脉冲'), findsOneWidget);
      expect(_hold(_ping), findsOneWidget);
      expect(
        find.descendant(of: _hold(_ping), matching: find.text('按住 0.8 秒')),
        findsOneWidget,
      );
      for (final name in [_lights, _gear, _coupled]) {
        expect(_hold(name), findsNothing);
      }
      // Dangerous ids stay locked in normal mode and never ask for confirmation.
      expect(_cardText('v_eject', '弹射'), findsOneWidget);
      expect(_cardText('v_eject', '锁定 · 仅游戏内'), findsOneWidget);
      await tester.tap(_card('v_eject'), warnIfMissed: false);
      await tester.pump();
      expect(calls, isEmpty);
      expect(find.byKey(const Key('deck-confirm')), findsNothing);

      // Green key face and indicator mean live telemetry only.
      expect(_indicator(tester, _coupled), good);
      expect(_indicator(tester, _lights), blue);
      expect(_indicator(tester, 'v_eject'), isNot(good));
      expect(_indicator(tester, 'v_eject'), isNot(blue));
    },
  );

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
      expect(_indicator(tester, _lights), blue);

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
      expect(_indicator(tester, _lights), good);
      expect(_receipt(tester), '请求已受理 · 以遥测为准');
      expect(calls, hasLength(1));
    },
  );

  testWidgets(
    'pending shows an indeterminate spinner; static mode keeps text',
    (tester) async {
      final reply = Completer<Json>();
      final moving = _model(motion: true, send: (Json c) => reply.future);
      await _pump(tester, moving);
      await tester.tap(_card(_lights));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('deck-receipt')),
          matching: find.textContaining('%'),
        ),
        findsNothing,
      );
      reply.complete(<String, dynamic>{'status': 1});
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(_receipt(tester), '请求已受理 · 以遥测为准');

      // Static motion keeps a static ring and the status text, no spinner.
      final reply2 = Completer<Json>();
      final still = _model(motion: false, send: (Json c) => reply2.future);
      await _pump(tester, still, panelKey: UniqueKey());
      await tester.tap(_card(_lights));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(_receipt(tester), '处理中');
      reply2.complete(<String, dynamic>{'status': 1});
      await tester.pumpAndSettle();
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
      expect(_cardText('v_self_destruct', '自毁'), findsOneWidget);
      expect(_cardText('v_self_destruct', '锁定 · 仅游戏内'), findsOneWidget);
      expect(_hold('v_self_destruct'), findsNothing);
      await tester.tap(_card('v_self_destruct'), warnIfMissed: false);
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
      final idle = find.descendant(of: hold, matching: find.text('按住 0.8 秒'));
      final armed = find.descendant(of: hold, matching: find.text('松开发送'));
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

  testWidgets(
    'search accepts Chinese labels and raw IDs, category filters, and paging resets on filter',
    (tester) async {
      final extra = [
        ..._sampleActions,
        _action('v_atc_request', category: 'spaceship_target_hailing'),
        _action('v_starmap', category: 'spaceship_docking'),
      ];
      final model = _model(actions: extra);
      await _pump(tester, model, size: const Size(1280, 760));
      expect(find.text('14 项'), findsOneWidget);
      expect(find.byKey(const Key('deck-page')), findsOneWidget);
      expect(find.text('1 / 2 页'), findsOneWidget);
      expect(_card('v_starmap'), findsNothing);

      await tester.tap(find.byKey(const Key('deck-next')));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2 页'), findsOneWidget);
      expect(_card('v_starmap'), findsOneWidget);
      expect(_card(_lights), findsNothing);
      await tester.tap(find.byKey(const Key('deck-prev')));
      await tester.pumpAndSettle();
      expect(_card(_lights), findsOneWidget);

      final search = find.byKey(const Key('deck-search'));
      await tester.enterText(search, '外部');
      await tester.pump();
      expect(find.text('1 项'), findsOneWidget);
      expect(_card(_lights), findsOneWidget);
      expect(_card(_ping), findsNothing);

      await tester.enterText(search, 'PING');
      await tester.pump();
      expect(_card(_ping), findsOneWidget);
      expect(_card(_lights), findsNothing);

      await tester.enterText(search, 'v_toggle_landing');
      await tester.pump();
      expect(_card(_gear), findsOneWidget);
      expect(find.text('1 项'), findsOneWidget);

      await tester.enterText(search, '不存在的动作');
      await tester.pump();
      expect(find.text('没有匹配的动作'), findsOneWidget);
      expect(_card(_gear), findsNothing);
      await tester.tap(find.byKey(const Key('deck-clear-filter')));
      await tester.pumpAndSettle();
      expect(find.text('14 项'), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);

      // Category menu uses live SDK categories; changing it returns to page one.
      await tester.tap(find.byKey(const Key('deck-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deck-category')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deck-cat-lights_controller')));
      await tester.pumpAndSettle();
      expect(find.text('1 项'), findsOneWidget);
      expect(_card(_lights), findsOneWidget);
      expect(_card(_gear), findsNothing);
      expect(find.byKey(const Key('deck-page')), findsNothing);

      await tester.tap(find.byKey(const Key('deck-category')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deck-cat-all')));
      await tester.pumpAndSettle();
      expect(find.text('14 项'), findsOneWidget);
      expect(_card(_gear), findsOneWidget);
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
      expect(_cardText(_ping, '轻触一次'), findsOneWidget);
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
      expect(find.text('松开发送'), findsOneWidget);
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

  for (final (height, extra) in [
    (680.0, ''),
    (720.0, ''),
    (680.0, 'pager'),
    (720.0, 'alarm'),
  ]) {
    testWidgets(
      'split view: third row stays above the receipt at $height $extra',
      (tester) async {
        if (height == 720) {
          const safe = FakeViewPadding(top: 24, bottom: 20);
          tester.view
            ..padding = safe
            ..viewPadding = safe;
        }
        var calls = 0;
        final model = _model(
          send: (_) async {
            calls++;
            return {'status': 4};
          },
        );
        if (extra == 'pager') {
          model.receive(
            _packet(actions: [..._sampleActions, _action('custom')], epoch: 2),
          );
        } else if (extra == 'alarm') {
          model.receive(_packet()..['alarms'] = ['舰体受击']);
        }
        await _pump(tester, model, size: Size(800, height));
        final keys = {
          'v_ifcs_toggle_gforce_safety': '开启',
          'v_toggle_all_doors': '关闭',
          'v_power_toggle_thrusters': '已供电',
        };
        final before = {
          for (final id in keys.keys) id: tester.getRect(_card(id)),
        };
        await tester.tap(_card(_lights));
        await tester.pumpAndSettle();
        final bar = find.byKey(const Key('deck-sticky-receipt'));
        expect(tester.getSemantics(bar).label, contains('已限频'));
        for (final MapEntry(key: id, value: status) in keys.entries) {
          expect(tester.getRect(_card(id)), before[id]);
          expect(
            tester.getBottomLeft(_cardText(id, status)).dy,
            lessThanOrEqualTo(tester.getTopLeft(bar).dy),
            reason: id,
          );
        }
        expect(tester.getSize(_hold(_ping)).height, greaterThanOrEqualTo(48));
        expect(calls, 1);
      },
    );
  }

  for (final scale in [1.0, 1.6]) {
    testWidgets(
      'split view: first and last row give one visible receipt at $scale',
      (tester) async {
        var calls = 0;
        final model = _model(
          send: (_) async {
            final status = [1, 7, 4, null][calls++ % 4];
            if (status == null) return Completer<Json>().future;
            return {'status': status};
          },
        );
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const safe = FakeViewPadding(top: 24, bottom: 20);
        tester.view
          ..padding = safe
          ..viewPadding = safe;
        await _pump(tester, model, size: const Size(800, 720));
        final inline = find.byKey(const Key('deck-receipt'));
        final bar = find.byKey(const Key('deck-sticky-receipt'));
        expect(tester.getTopLeft(inline).dy, greaterThan(720));
        for (final (id, name) in [
          (_lights, '外部灯光'),
          ('v_power_toggle_weapons', '武器'),
        ]) {
          final key = _card(id);
          if (id != _lights) {
            await tester.ensureVisible(key);
            await tester.pumpAndSettle();
          }
          final before = tester.getRect(key);
          for (final result in ['已受理', '游戏已阻止', '已限频', '回执未知']) {
            model.receive(_packet(ticket: 'next$calls'));
            await tester.pump();
            await tester.tap(key);
            await tester.pumpAndSettle();
            if (result == '回执未知') {
              expect(_receipt(tester), '处理中');
              await tester.pump(const Duration(seconds: 5));
              await tester.pumpAndSettle();
            }
            expect(tester.getRect(key), before);
            expect(bar, id == _lights ? findsOneWidget : findsNothing);
            final visible = id == _lights ? bar : inline;
            expect(tester.getTopLeft(visible).dy, greaterThanOrEqualTo(92));
            expect(tester.getBottomLeft(visible).dy, lessThanOrEqualTo(632));
            final node = tester.getSemantics(visible);
            expect(
              node.getSemanticsData().flagsCollection.isLiveRegion,
              isTrue,
            );
            expect(node.label, contains('$name · 单次'));
            expect(node.label, contains(result));
            if (id == _lights) {
              expect(
                tester.widget<Semantics>(inline).properties.liveRegion,
                isFalse,
              );
            }
          }
        }
        expect(calls, 8);
        await tester.ensureVisible(_card(_lights));
        await tester.pumpAndSettle();
        expect(bar, findsOneWidget);
        model.clear('设备已断开');
        await tester.pumpAndSettle();
        expect(bar, findsNothing);
      },
    );
  }

  testWidgets('iPad IME: keep composing across keyboard and split resizing', (
    tester,
  ) async {
    final model = _model(send: (_) => fail('Typing cannot send a command'));
    const safe = FakeViewPadding(top: 24, bottom: 20);
    tester.view
      ..padding = safe
      ..viewPadding = safe;
    await _pump(tester, model, size: const Size(1180, 820));
    final field = find.byKey(const Key('deck-search'));
    final input = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    await tester.showKeyboard(field);
    final focus = tester.widget<EditableText>(input).focusNode;
    final position = tester.getTopLeft(field);
    for (final (width, keyboard, text) in <(double, double, String)>[
      (1180, 0, '外'),
      (1180, 320, '外部'),
      (800, 320, '外部灯'),
      (507, 320, '外部灯光'),
      (1180, 320, '外部灯光'),
      (1180, 0, '外部灯光'),
    ]) {
      final edit = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: TextRange(start: 0, end: text.length),
      );
      tester.testTextInput.updateEditingValue(edit);
      await tester.pump();
      tester.view
        ..physicalSize = Size(width, 820)
        ..padding = keyboard == 0 ? safe : const FakeViewPadding(top: 24)
        ..viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue, reason: '$width / $keyboard');
      expect(tester.widget<EditableText>(input).controller.value, edit);
      if (width == 1180) expect(tester.getTopLeft(field), position);
      expect(_card(_lights), findsOneWidget);
      expect(_card(_ping), findsNothing);
    }
    expect(model.receipt, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('phone keeps the last result above navigation at the back row', (
    tester,
  ) async {
    var calls = 0;
    final model = _model(
      send: (command) async {
        calls++;
        if (calls == 4) return Completer<Json>().future;
        return {
          'status': [1, 7, 4][calls - 1],
        };
      },
    );
    await _pump(tester, model, size: const Size(390, 844));
    final key = _card('v_power_toggle_thrusters');
    final bar = find.byKey(const Key('deck-sticky-receipt'));
    await tester.ensureVisible(_card('v_eject'));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(_receiptText()).dy, lessThan(0));
    for (final result in ['已受理', '游戏已阻止', '已限频', '回执未知']) {
      model.receive(_packet(ticket: 'new$calls'));
      await tester.pump();
      await tester.tap(key);
      await tester.pump();
      if (calls == 4) await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      final node = tester.getSemantics(bar);
      expect(node.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
      expect(node.label, contains('引擎 · 单次'));
      expect(node.label, contains(result));
      expect(
        tester.getBottomLeft(key).dy,
        lessThanOrEqualTo(tester.getTopLeft(bar).dy),
      );
      expect(
        tester.getBottomLeft(bar).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('操控台').last).dy),
      );
    }
    expect(calls, 4);
    await tester.ensureVisible(find.byKey(const Key('deck-receipt')));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(_receipt(tester), contains('回执未知'));
    model.clear('已断开');
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(find.text('已断开'), findsOneWidget);
    expect(model.actionDescription, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another finger entering layout mode cancels an armed hold', (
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
    final finger = await tester.startGesture(tester.getCenter(_hold(_ping)));
    await tester.pump(const Duration(milliseconds: 850));
    await tester.tap(find.byKey(const Key('deck-edit')));
    await tester.pump();
    expect(_hold(_ping), findsNothing);
    await finger.up();
    await tester.pump();
    expect(calls, isEmpty);
  });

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

  testWidgets('layout save failure is reported rather than silently kept', (
    tester,
  ) async {
    final model = _model();
    await _pump(tester, model, store: _FailingDeckStore());
    await tester.tap(find.byKey(const Key('deck-edit')));
    await tester.pump();
    await tester.tap(_card(_lights));
    await tester.pump();
    await tester.tap(_card(_gear));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deck-order-error')), findsOneWidget);
    expect(find.text('布局未保存 · 仅本次排列生效'), findsOneWidget);
    // The swap still applies for this session only.
    expect(
      tester.getCenter(_card(_lights)).dx,
      lessThan(tester.getCenter(_card(_gear)).dx),
    );
  });

  testWidgets('station number shortcuts do not fire while searching', (
    tester,
  ) async {
    final model = _model();
    await _pump(tester, model);
    expect(model.station, 'deck');

    // Outside the search field, station digits still switch stations.
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    expect(model.station, 'combat');
    model.select('deck');
    await tester.pumpAndSettle();

    final search = find.byKey(const Key('deck-search'));
    await tester.tap(search);
    await tester.enterText(search, '1');
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    expect(model.station, 'deck');
    expect(find.byKey(const Key('deck-search')), findsOneWidget);
  });

  testWidgets('deck states clear old keys and lock without stale actions', (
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
    expect(_card(_lights), findsOneWidget);

    model.receive(_packet(deckState: 'loading', actions: const [], time: 1100));
    await tester.pump();
    expect(find.text('正在核对动作…'), findsOneWidget);
    expect(find.byKey(const Key('deck-card-$_lights')), findsNothing);

    model.receive(_packet(deckState: 'failed', actions: const [], time: 1200));
    await tester.pump();
    expect(find.text('清单读取失败'), findsOneWidget);
    expect(_card(_lights), findsNothing);

    model.receive(_packet(deckState: 'empty', actions: const [], time: 1300));
    await tester.pump();
    expect(find.text('游戏未列出动作'), findsOneWidget);

    model.receive(
      _packet(
        deckState: 'locked',
        actions: const [],
        seated: false,
        time: 1400,
      ),
    );
    await tester.pump();
    expect(find.textContaining('已锁定'), findsOneWidget);
    expect(find.textContaining('回到驾驶席'), findsOneWidget);
    expect(_card(_lights), findsNothing);

    model.receive(
      _packet(deckState: 'readonly', actions: const [], time: 1500),
    );
    await tester.pump();
    expect(find.text('只读浏览'), findsOneWidget);
    expect(_card(_lights), findsNothing);

    // Readonly rows, if supplied, remain browsable but cannot send.
    model.receive(_packet(deckState: 'readonly', time: 1600));
    await tester.pump();
    await tester.tap(_card(_lights), warnIfMissed: false);
    await tester.pump();
    expect(calls, isEmpty);

    model.receive(_packet(time: 1700));
    await tester.pump();
    expect(_card(_lights), findsOneWidget);
    await tester.tap(_card(_lights));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));

    // Loss of the whole frame takes the deck and stale keys off screen.
    model.receive(<String, dynamic>{'status': 'reconnecting'});
    await tester.pump();
    expect(_card(_lights), findsNothing);
    expect(find.textContaining('实时读数已清除'), findsOneWidget);
    model.receive(_packet(time: 1800, epoch: 3));
    await tester.pump();
    expect(_card(_lights), findsOneWidget);
  });

  testWidgets(
    'edit mode swaps without sending and saves ordering per ship class',
    (tester) async {
      final calls = <Json>[];
      final store = MemoryDeckOrderStore();
      final model = _model(
        send: (Json c) async {
          calls.add(c);
          return <String, dynamic>{'status': 1};
        },
      );
      await _pump(tester, model, store: store);

      final gearX = tester.getCenter(_card(_gear)).dx;
      final lightX = tester.getCenter(_card(_lights)).dx;
      expect(lightX, greaterThan(gearX));

      await tester.tap(find.byKey(const Key('deck-edit')));
      await tester.pump();
      expect(find.text('结束排序'), findsOneWidget);
      expect(_receipt(tester), '依次点两键互换');
      expect(find.text('只改本船布局，不触发动作。'), findsOneWidget);
      expect(_hold(_ping), findsNothing);
      expect(_cardText(_lights, '选中换位'), findsOneWidget);

      await tester.tap(_card(_lights));
      await tester.pump();
      expect(_cardText(_lights, '已选择'), findsOneWidget);
      await tester.tap(_card(_gear));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(
        tester.getCenter(_card(_lights)).dx,
        lessThan(tester.getCenter(_card(_gear)).dx),
      );
      expect(await store.read('Test'), [
        _lights,
        _gear,
        'v_light_amplification_toggle',
        _ping,
        _coupled,
        'v_ifcs_speed_limiter_toggle',
        'v_ifcs_toggle_gforce_safety',
        'v_toggle_all_doors',
        'v_power_toggle_thrusters',
        'v_power_toggle_weapons',
        'v_power_toggle_shields',
        'v_eject',
      ]);

      // Swapping never triggers even the dangerous id.
      await tester.tap(_card('v_eject'));
      await tester.pump();
      await tester.tap(_card('v_eject'));
      await tester.pump();
      expect(calls, isEmpty);

      await tester.tap(find.byKey(const Key('deck-edit')));
      await tester.pump();
      expect(find.text('调整顺序'), findsOneWidget);
      expect(_hold(_ping), findsOneWidget);

      // Another ship class keeps the roster order and its own layout.
      model.receive(_packet(key: 'Other', time: 1100));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(_card(_gear)).dx,
        lessThan(tester.getCenter(_card(_lights)).dx),
      );
      await tester.tap(find.byKey(const Key('deck-edit')));
      await tester.pump();
      await tester.tap(_card('v_power_toggle_shields'));
      await tester.pump();
      await tester.tap(_card('v_power_toggle_thrusters'));
      await tester.pumpAndSettle();
      final other = (await store.read('Other'))!;
      expect(
        other.indexOf('v_power_toggle_shields'),
        lessThan(other.indexOf('v_power_toggle_thrusters')),
      );
      await tester.tap(find.byKey(const Key('deck-edit')));
      await tester.pump();

      // Returning to Test restores its earlier order.
      model.receive(_packet(key: 'Test', time: 1200));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(_card(_lights)).dx,
        lessThan(tester.getCenter(_card(_gear)).dx),
      );

      // A fresh model using the same store restores the per-ship order too.
      final fresh = _model();
      await _pump(tester, fresh, store: store, panelKey: UniqueKey());
      expect(
        tester.getCenter(_card(_lights)).dx,
        lessThan(tester.getCenter(_card(_gear)).dx),
      );
    },
  );

  testWidgets('edit mode disables while pending', (tester) async {
    final reply = Completer<Json>();
    final model = _model(send: (Json c) => reply.future);
    await _pump(tester, model);
    await tester.tap(_card(_lights));
    await tester.pump();
    await tester.tap(find.byKey(const Key('deck-edit')), warnIfMissed: false);
    await tester.pump();
    expect(find.text('结束排序'), findsNothing);
    expect(find.text('调整顺序'), findsOneWidget);
    reply.complete(<String, dynamic>{'status': 1});
    await tester.pumpAndSettle();
  });

  for (final size in [
    const Size(1440, 900),
    const Size(1280, 800),
    const Size(1280, 760),
    const Size(1024, 768),
    const Size(800, 1280),
    const Size(390, 844),
    const Size(320, 568),
    const Size(844, 390),
  ]) {
    testWidgets('07 responsive · $size', (tester) async {
      final model = _model();
      await _pump(tester, model, size: size);
      expect(tester.takeException(), isNull);
      expect(_card(_lights), findsOneWidget);
      expect(find.byTooltip('自定义状态栏'), findsOneWidget);
      expect(find.text('等待手动操作'), findsOneWidget);

      final card = tester.getRect(_card(_lights));
      final receipt = tester.getRect(find.byKey(const Key('deck-receipt')));
      final width = size.width;
      if (width >= 1020 && size.height >= 560) {
        // Wide R5 rail sits to the right of the key grid.
        expect(receipt.left, greaterThan(card.right));
        expect(find.text('遥测反馈'), findsOneWidget);
      } else if (width <= 680 && size.height > 520) {
        // Phone puts the receipt before the searchable key pad.
        expect(receipt.top, lessThan(card.top));
        expect(find.text('遥测反馈'), findsNothing);
      } else if (size.height > 520) {
        // Tablet stacks the rail under the keys.
        expect(receipt.top, greaterThan(card.bottom));
      } else {
        // Short landscape compacts the rail above the keys and drops notes.
        expect(receipt.top, lessThan(card.top));
        expect(find.text('遥测反馈'), findsNothing);
      }
      expect(find.byKey(const Key('deck-search')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('deck-search'))).width,
        greaterThan(80),
      );
    });
  }

  // This last proof writes PNGs with dart:io; the gesture tests above run on both.
  if (kIsWeb) return;
  testWidgets('captures R5 07 screenshots with loaded fonts', (tester) async {
    await tester.runAsync(() async {
      for (final (family, asset) in [
        ('Vega', 'assets/NotoSansCJKsc-Bold.otf'),
        ('Arimo', 'assets/Arimo.ttf'),
        ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
      }
    });

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final boundary = GlobalKey();

    Future<void> shot(
      String name,
      ScreenModel model,
      Size size, {
      bool edit = false,
      Future<void> Function()? interact,
    }) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: cockpitTheme(),
            home: Panel(
              key: UniqueKey(),
              model: model,
              remote: true,
              onSettings: () {},
              deckStore: MemoryDeckOrderStore(),
            ),
          ),
        ),
      );
      final context = tester.element(find.byType(Panel));
      await tester.runAsync(() async {
        await precacheImage(const AssetImage('art/horizon.webp'), context);
      });
      await tester.pumpAndSettle();
      if (edit) {
        await tester.tap(find.byKey(const Key('deck-edit')));
        await tester.pump();
        await tester.tap(_card(_lights));
        await tester.pump();
      }
      await interact?.call();
      expect(tester.takeException(), isNull);
      final layer =
          boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await layer.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        final dir = await Directory('build/deck-screens')
            .create(recursive: true);
        await File('${dir.path}/$name.png')
            .writeAsBytes(data!.buffer.asUint8List());
      });
    }

    final model = _model()..samples = 4228;
    await shot('ready-1280x760', model, const Size(1280, 760));
    await shot('ready-1280x800', model, const Size(1280, 800));
    await shot('edit-1280x760', model, const Size(1280, 760), edit: true);
    await shot('tablet-800x1280', model, const Size(800, 1280));
    await shot(
      'split-680',
      _model(send: (_) async => {'status': 4}),
      const Size(800, 680),
      interact: () async {
        await tester.tap(_card(_lights));
        await tester.pumpAndSettle();
      },
    );
    const safe = FakeViewPadding(top: 24, bottom: 20);
    tester.view
      ..padding = safe
      ..viewPadding = safe;
    for (final last in [false, true]) {
      await shot(
        last ? 'split-last' : 'split-first',
        _model(send: (_) async => {'status': last ? 7 : 4}),
        const Size(800, 720),
        interact: () async {
          final target = _card(last ? 'v_power_toggle_weapons' : _lights);
          if (last) await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('deck-sticky-receipt')),
            last ? findsNothing : findsOneWidget,
          );
        },
      );
    }
    tester.view.resetPadding();
    tester.view.resetViewPadding();
    await shot('phone-390x844', model, const Size(390, 844));
    await shot('landscape-844x390', model, const Size(844, 390));
    final limited = _model(send: (_) async => {'status': 4});
    await shot(
      'keyboard-hold',
      limited,
      const Size(1280, 800),
      interact: () async {
        Focus.of(tester.element(_hold(_ping))).requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        await tester.pump(const Duration(milliseconds: 850));
        expect(find.text('松开发送'), findsOneWidget);
      },
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    await shot('hold-limited', limited, const Size(1280, 800));
    await shot(
      'phone-timeout',
      _model(send: (_) => Completer<Json>().future),
      const Size(390, 844),
      interact: () async {
        await tester.ensureVisible(_card('v_eject'));
        await tester.pumpAndSettle();
        await tester.tap(_card('v_power_toggle_thrusters'));
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('自定义状态栏'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('deck-sticky-receipt')), findsOneWidget);
      },
    );
    await shot(
      'accessible-hold',
      _model(),
      const Size(390, 844),
      interact: () async {
        final node = tester.getSemantics(_hold(_ping));
        node.owner!.performAction(node.id, ui.SemanticsAction.tap);
        await tester.pumpAndSettle();
      },
    );
  });
}

class _FailingDeckStore implements DeckOrderStore {
  @override
  Future<List<String>?> read(String key) async => null;

  @override
  Future<bool> write(String key, List<String> order) async => false;
}
