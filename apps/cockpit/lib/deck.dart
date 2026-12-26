// Cockpit action dock. Only a live game roster can enable a key.
// The game's `ListTriggerableActions` result is the only source of actions.
// The bundled catalog adds Chinese labels, category hints and protected ids;
// unknown ids are always confirmed with their raw id, category and hold mode.
// A gesture sends at most one command. Nothing updates locally after an RPC:
// Receipts never predict changes to telemetry.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show SynchronousFuture;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model.dart';
import 'skyline.dart';
import 'status_strip.dart';
import 'wings.dart' show circuits;

part 'deck/catalog.dart';
part 'deck/controls.dart';
part 'deck/receipt.dart';

const _maxKeys = 8;
const _holdThreshold = Duration(milliseconds: 800);
const _holdDistance = 16.0;
const _holdValue = 800;

const _toolbarFill = Color(0xff21383e);
const _line = Color(0xff294350);
const _plate = Color(0xff102332);
const _holdFill = Color(0xff193650);
const _liveText = Color(0xffa3edd5);

String _stateToken(ScreenModel model) {
  final frame = model.frame;
  final s = frame.state;
  return [
    model.station,
    model.commonDeck,
    model.deckRevision,
    model.deckState,
    model.pending,
    s['key'],
    s['seated'],
    s['pilot'],
    frame.unavailable?.reason,
  ].join('|');
}

bool _validActionName(String name) =>
    name.isNotEmpty && RegExp(r'^[!-~]+$').hasMatch(name);

class CockpitDeck extends StatefulWidget {
  const CockpitDeck({
    super.key,
    required this.model,
    required this.remote,
    this.store,
  });

  final ScreenModel model;
  final bool remote;
  final DeckOrderStore? store;

  @override
  State<CockpitDeck> createState() => _CockpitDeckState();
}

class _CockpitDeckState extends State<CockpitDeck> with WidgetsBindingObserver {
  late final _DeckOrder _order;
  DeckCatalog _catalog = DeckCatalog.empty;
  int _page = 0;
  late String _layoutKey;
  late String _token;
  // One dwell at a time, owned by a pointer ID or a physical key. The timer
  // only changes the prompt; a matching release is required to submit.
  Timer? _holdTimer;
  String? _holdName;
  Object? _holdInput;
  Offset? _holdStart;
  bool _holdArmed = false;
  int _holdRevision = 0;
  String _holdToken = '';
  bool _confirmOpen = false;
  final _unsaved = <String>{};
  bool get _saveFailed => _unsaved.contains(_layoutKey);

  void _loadOrder(String key) {
    unawaited(
      _order.load(key).then((_) {
        if (!mounted) return;
        setState(() {});
      }),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _order = _DeckOrder(widget.store ?? _defaultStore());
    _layoutKey = _layoutKeyOf(widget.model);
    _token = _stateToken(widget.model);
    _loadOrder(_layoutKey);
    final cached = DeckCatalog.cached;
    if (cached != null) {
      _catalog = cached;
    } else {
      unawaited(
        DeckCatalog.load()
            .then((catalog) {
              if (!mounted) return;
              setState(() => _catalog = catalog);
            })
            .catchError((Object _) {
              // The safety fallback still locks protected ids and confirms unknowns.
            }),
      );
    }
  }

  @override
  void didUpdateWidget(covariant CockpitDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    final model = widget.model;
    final nextToken = _stateToken(model);
    final nextKey = _layoutKeyOf(model);
    if (nextToken != _token) {
      _token = nextToken;
      _cancelHold(rebuild: false);
      if (nextKey != _layoutKey) {
        _page = 0;
        _layoutKey = nextKey;
        _loadOrder(nextKey);
      }
    }
  }

  bool _foreground = true;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MainApp keeps the station mounted beneath settings; overlays must disarm it.
    _foreground = TickerMode.valuesOf(context).enabled;
    if (!_foreground || ModalRoute.isCurrentOf(context) == false) {
      _cancelHold(rebuild: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancelHold();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _holdTimer?.cancel();
    super.dispose();
  }

  bool get _interactive {
    final m = widget.model;
    final s = m.frame.state;
    return _foreground &&
        m.deckState == 'ready' &&
        !m.pending &&
        m.frame.seated &&
        s['pilot'] == true;
  }

  bool _canSendNow(DeckAction action, int revision, String token) {
    final m = widget.model;
    return mounted &&
        revision == m.deckRevision &&
        token == _stateToken(m) &&
        _interactive &&
        !action.isProtected;
  }

  Map<String, DeckAction> _actions() {
    final actions = <String, DeckAction>{};
    for (final raw in widget.model.actions) {
      final name = raw['action_name'];
      if (name is! String ||
          !_validActionName(name) ||
          actions.containsKey(name)) {
        continue;
      }
      final action = DeckAction.parse(raw, _catalog, widget.model.frame.state);
      if (!action.isProtected) actions[name] = action;
    }
    return actions;
  }

  List<String> _selection(Map<String, DeckAction> actions) {
    final saved = _order.get(_layoutKey) ?? const [];
    // A missing favorite stays in its original slot. Never silently replace
    // a pilot's key with a different command when the live roster changes.
    if (saved.isNotEmpty) {
      final valid = saved
          .where(_validActionName)
          .where((name) => !_catalog.isProtected(name))
          .toSet()
          .take(_maxKeys)
          .toList();
      if (valid.isNotEmpty) return valid;
    }
    return {
      ..._feedbackPriority.where(actions.containsKey),
      ...actions.keys,
    }.take(_maxKeys).toList();
  }

  Future<void> _customize(
    Map<String, DeckAction> actions,
    List<String> selected,
  ) async {
    _cancelHold();
    final token = _token, key = _layoutKey;
    final result = await showDialog<List<String>>(
      context: context,
      builder: (_) => _Picker(
        model: widget.model,
        token: token,
        actions: actions,
        initial: selected,
      ),
    );
    if (!mounted || result == null || token != _stateToken(widget.model)) {
      return;
    }
    final saved = _order.save(key, result);
    setState(() {
      _page = 0;
      _unsaved.remove(key);
    });
    final ok = await saved;
    if (mounted && !ok) setState(() => _unsaved.add(key));
  }

  void _onCardTap(DeckAction action, String renderedToken) {
    final m = widget.model;
    if (!mounted || _confirmOpen || renderedToken != _stateToken(m)) return;
    if (!_interactive || action.isProtected) return;
    final revision = m.deckRevision;
    final token = _stateToken(m);
    if (action.unknown) {
      unawaited(_confirmAction(action, 0, revision, token));
    } else {
      unawaited(m.trigger(action.name, 0, revision, label: action.label));
    }
  }

  void _holdDown(DeckAction action, Object input, Offset? position) {
    if (!_interactive ||
        _confirmOpen ||
        action.isProtected ||
        !action.holdable) {
      return;
    }
    _cancelHold(rebuild: _holdArmed);
    final revision = widget.model.deckRevision;
    final token = _stateToken(widget.model);
    _holdName = action.name;
    _holdInput = input;
    _holdStart = position;
    _holdRevision = revision;
    _holdToken = token;
    _holdArmed = false;
    _holdTimer = Timer(_holdThreshold, () {
      if (!mounted || _holdName != action.name) return;
      if (_holdInput != input) return;
      if (!_canSendNow(action, revision, token)) {
        _cancelHold();
        return;
      }
      setState(() => _holdArmed = true);
    });
  }

  void _holdMove(DeckAction action, PointerMoveEvent event) {
    if (_holdName != action.name || _holdInput != event.pointer) return;
    final start = _holdStart;
    if (start != null && (event.position - start).distance > _holdDistance) {
      _cancelHold();
    }
  }

  void _holdUp(DeckAction action, Object input) {
    if (_holdName != action.name || _holdInput != input) return;
    final armed = _holdArmed;
    final revision = _holdRevision;
    final token = _holdToken;
    _cancelHold();
    if (!armed || !_canSendNow(action, revision, token)) return;
    if (action.unknown) {
      unawaited(_confirmAction(action, _holdValue, revision, token));
    } else {
      unawaited(
        widget.model.trigger(
          action.name,
          _holdValue,
          revision,
          label: action.label,
        ),
      );
    }
  }

  void _holdCancel(DeckAction action, Object? input) {
    if (_holdName != action.name) return;
    if (input == null
        ? _holdInput is PhysicalKeyboardKey
        : _holdInput == input) {
      _cancelHold();
    }
  }

  void _accessibleHold(DeckAction action, String token) {
    // A screen reader activation has no key-up. Require a second, explicit
    // confirmation of this single hold instead of simulating a timed press.
    if (!action.holdable) return;
    _cancelHold();
    unawaited(
      _confirmAction(action, _holdValue, widget.model.deckRevision, token),
    );
  }

  void _cancelHold({bool rebuild = true}) {
    final had = _holdName != null || _holdArmed;
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdName = null;
    _holdInput = null;
    _holdStart = null;
    _holdArmed = false;
    if (had && rebuild && mounted) setState(() {});
  }

  Future<void> _confirmAction(
    DeckAction action,
    int hold,
    int revision,
    String token,
  ) async {
    if (_confirmOpen || !mounted) return;
    final m = widget.model;
    if (m.pending ||
        m.deckState != 'ready' ||
        m.deckRevision != revision ||
        _stateToken(m) != token ||
        !_interactive ||
        action.isProtected) {
      return;
    }
    _confirmOpen = true;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _ConfirmDialog(
        model: m,
        action: action,
        hold: hold,
        revision: revision,
        token: token,
      ),
    );
    _confirmOpen = false;
    if (!mounted || ok != true) return;
    if (!_canSendNow(action, revision, token)) return;
    await m.trigger(action.name, hold, revision, label: action.label);
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final actions = _actions();
    final keys = _selection(actions);
    final token = _stateToken(model);
    final hint = switch (model.deckState) {
      'loading' => '正在核对动作…',
      'failed' => '清单读取失败 · 请检查 Game Telemetry Actions',
      'readonly' => '等待游戏提供操控信息',
      'ready' when model.frame.state['pilot'] != true => '已锁定 · 请回到驾驶席',
      'ready' when _order.get(_layoutKey) == null =>
        model.commonDeck ? '正在读取通用方案…' : '正在读取本船方案…',
      'ready' when actions.isNotEmpty => null,
      'empty' || 'ready' => '没有可用动作 · 请检查座位与游戏设置',
      _ => '操控已锁定 · 请检查驾驶席和连接',
    };
    final hold = (
      start: _holdDown,
      move: _holdMove,
      release: _holdUp,
      cancel: _holdCancel,
      confirm: (DeckAction action) => _accessibleHold(action, token),
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hint == null && (_saveFailed || model.receipt.isNotEmpty))
            _Receipt(model, failed: _saveFailed),
          SizedBox(
            height: 62,
            child: LayoutBuilder(
              builder: (context, box) {
                if (hint != null) {
                  return Row(
                    spacing: 10,
                    children: [
                      glyph('lock', 20, dim),
                      Expanded(
                        child: Text(
                          hint,
                          style: type(14, dim),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  );
                }
                final phone = box.maxWidth < 660;
                final gap = phone ? 4.0 : 8.0;
                final tool = phone ? 44.0 : 48.0;
                final scopeWidth = phone ? 48.0 : 80.0;
                final space = box.maxWidth - tool - scopeWidth - 2 * gap;
                // Keep two keys at 390 px, including the separate hold target
                // (48 + 4 px) and 48 px of label after 4 px of padding.
                final minWidth = phone ? 104.0 : 112.0;
                final paginate = space + gap < (minWidth + gap) * keys.length;
                final room = space - (paginate ? tool + gap : 0);
                final count = ((room + gap) / (minWidth + gap)).floor().clamp(
                  1,
                  keys.length,
                );
                final pages = (keys.length / count).ceil();
                final page = _page.clamp(0, pages - 1);
                final visible = keys.skip(page * count).take(count);
                final width = ((room + gap) / count - gap).clamp(0.0, 235.0);
                return Row(
                  spacing: gap,
                  children: [
                    for (final name in visible)
                      SizedBox(
                        width: width,
                        child: _DockKey(
                          key: ValueKey((token, name)),
                          action: actions[name],
                          name: name,
                          label:
                              _catalog.feedback[name]?.first ??
                              _catalog.labels[name] ??
                              name,
                          enabled:
                              _interactive && model.command(name, 0) != null,
                          armed: _holdArmed && _holdName == name,
                          tap: (action) => _onCardTap(action, token),
                          hold: hold,
                        ),
                      ),
                    if (visible.length < count || (width + gap) * count <= room)
                      const Spacer(),
                    if (pages > 1)
                      SizedBox(
                        width: tool,
                        child: TextButton(
                          key: const Key('deck-next'),
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(48, 52),
                          ),
                          onPressed: () {
                            _cancelHold();
                            setState(() => _page = (page + 1) % pages);
                          },
                          child: Semantics(
                            label: '下一组按键',
                            child: fitted('${page + 1}/$pages ›', 14, ice),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: scopeWidth,
                      height: 56,
                      child: Tooltip(
                        message: model.commonDeck ? '切换到本船方案' : '切换到通用方案',
                        child: TextButton(
                          onPressed: !_interactive
                              ? null
                              : () {
                                  _cancelHold();
                                  model.switchDeck();
                                },
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            foregroundColor: ice,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            spacing: 3,
                            children: [
                              const Icon(Icons.swap_horiz, size: 22),
                              fitted(
                                model.commonDeck
                                    ? (phone ? '通用' : '通用方案')
                                    : (phone ? '本船' : '本船方案'),
                                14,
                                _interactive ? ice : dim,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: tool,
                      child: IconButton(
                        tooltip: '自定义操控台',
                        onPressed: _interactive
                            ? () => _customize(actions, keys)
                            : null,
                        icon: const Icon(Icons.tune),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
