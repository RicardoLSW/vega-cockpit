// KKPA-588 · 07 操控台 (R5 touchscreen station).
//
// The game's `Games Telemetry Actions` list is the only source of actions.
// The bundled catalog adds Chinese labels, category hints and protected ids;
// unknown ids are always confirmed with their raw id, category and hold mode.
// A gesture sends at most one command. Nothing updates locally after an RPC:
// key faces and the telemetry feedback rail read Frame.state only.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show SynchronousFuture;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model.dart';
import 'skyline.dart';
import 'status_strip.dart';

const _pageSize = 12;
const _holdThreshold = Duration(milliseconds: 800);
const _holdDistance = 16.0;
const _holdValue = 800;

const _toolbarFill = Color(0xff21383e);
const _line = Color(0xff294350);
const _plate = Color(0xff102332);
const _holdFill = Color(0xff193650);
const _cardTop = Color(0xff152a37);
const _cardBottom = Color(0xff0e1d2b);
const _cardTopLive = Color(0xff153639);
const _cardBottomLive = Color(0xff10262a);
const _cardLocked = Color(0xff101c27);
const _cardLockedDot = Color(0xff687b80);
const _liveText = Color(0xffa3edd5);

const _fallbackProtected = {
  'v_eject',
  'v_self_destruct',
  'v_jettison_volatile_cargo',
  'v_emergency_exit',
};

const _actionMarks = {
  'mobiglas': 'deck',
  'v_power_set_off': 'power',
  'v_power_set_on': 'power',
  'v_ifcs_gsafe_on': 'gsafe',
  'v_ifcs_gsafe_off': 'gsafe',
  'v_ifcs_proximity_assist_on': 'proximity',
  'v_ifcs_proximity_assist_off': 'proximity',
  'v_ifcs_gravity_compensation_on': 'gravity_generators',
  'v_ifcs_gravity_compensation_off': 'gravity_generators',
  'v_ifcs_core_on': 'cpu',
  'v_ifcs_core_off': 'cpu',
  'v_ifcs_wind_compensation_on': 'signal',
  'v_ifcs_wind_compensation_off': 'signal',
  'v_toggle_all_doorlocks': 'lock',
  'v_unlock_all_doors': 'unlock',
  'v_lock_all_doors': 'lock',
  'v_power_toggle': 'power',
  'v_power_toggle_shields': 'combat',
  'v_atc_request': 'signal',
  'v_atc_loading_area_request': 'signal',
  'v_starmap': 'navigate',
  'v_set_quantum_mode': 'quantum',
  'v_toggle_qdrive_engagement': 'drive',
  'v_flightready': 'ship',
  'v_set_flight_mode': 'flight',
  'v_set_guns_mode': 'weapons',
  'v_set_scan_mode': 'ping',
  'v_toggle_docking_request': 'target',
  'v_ifcs_speed_limiter_up': 'limit',
  'v_ifcs_speed_limiter_down': 'limit',
  'v_vtol_toggle': 'vertical',
  'v_ifcs_toggle_esp': 'target',
  'v_master_mode_cycle': 'flight',
  'v_open_all_doors': 'doors',
  'v_close_all_doors': 'doors',
  'v_deploy_landing_system': 'gear',
  'v_retract_landing_system': 'gear',
  'v_light_amplification_on': 'night',
  'v_light_amplification_off': 'night',
  'toggleEquipHelmet': 'helmet',
  'toggle_flashlight': 'lights',
  'v_ifcs_proximity_assist_toggle': 'proximity',
  'v_ifcs_speed_limiter_toggle': 'limit',
  'v_ifcs_vector_decoupling_toggle': 'coupled',
  'v_ifcs_toggle_gforce_safety': 'gsafe',
  'v_toggle_landing_system': 'gear',
  'v_lights': 'lights',
  'v_light_amplification_toggle': 'night',
  'v_toggle_all_doors': 'doors',
  'v_power_toggle_thrusters': 'engines',
  'v_power_toggle_weapons': 'weapons',
  'v_invoke_ping': 'ping',
};

const _ejectName = 'v_eject';

// Display hints only. Unknown categories keep the game's own text.
const _categoryStyle = {
  'spaceship_movement': ('飞行操纵', 'flight'),
  'spaceship_quantum': ('量子航行', 'quantum'),
  'spaceship_weapons': ('舰船武器', 'weapons'),
  'lights_controller': ('灯光', 'lights'),
  'seat_general': ('座位', 'helmet'),
  'spaceship_power': ('电力', 'powerplants'),
  'spaceship_salvage': ('打捞', 'ship'),
  'spaceship_mining': ('采矿', 'target'),
  'spaceship_scanning': ('扫描', 'ping'),
  'spaceship_general': ('舰船通用', 'ship'),
  'spaceship_docking': ('对接', 'target'),
  'spaceship_radar': ('雷达', 'signal'),
  'spaceship_target_hailing': ('通讯', 'signal'),
  'player': ('角色', 'person'),
  'player_choice': ('角色交互', 'person'),
  'player_emotes': ('表情动作', 'person'),
  'player_input_optical_tracking': ('视角追踪', 'night'),
};

const _feedbackPriority = [
  'v_toggle_landing_system',
  'v_lights',
  'v_invoke_ping',
  'v_toggle_all_doors',
  'v_lock_all_doors',
  'v_ifcs_vector_decoupling_toggle',
  'v_ifcs_speed_limiter_toggle',
  'v_ifcs_toggle_gforce_safety',
  'v_light_amplification_toggle',
  'v_power_toggle_thrusters',
  'v_power_toggle_weapons',
  'v_power_toggle_shields',
  'v_power_toggle',
  'v_unlock_all_doors',
];

const _switchPowerFields = {
  'powerplants',
  'engines',
  'weapons',
  'coolers',
  'life_support',
  'gravity_generators',
  'sensors',
  'shield_generators',
  'shield_emitters',
};

const _switchFields = {
  'gear',
  'doors',
  'lock',
  'lights',
  'cruise',
  'coupled',
  'night',
  'gsafe',
  'limit',
};

// Catalog icon fields that do not have a matching sc-icon file in this build.
const _iconAlias = {
  'shield_generators': 'combat',
  'shield_emitters': 'emit',
  'sensors': 'signal',
  'life_support': 'health',
  'coolers': 'cool',
};

// Files shipped by tool/assets.dart. Unknown fields fall back to the category.
const _knownIcons = {
  'altitude',
  'boost',
  'clock',
  'combat',
  'cool',
  'coupled',
  'cpu',
  'credit',
  'crime',
  'cruise',
  'decoy',
  'deck',
  'distance',
  'doors',
  'drive',
  'emit',
  'engines',
  'flight',
  'food',
  'gear',
  'gravity_generators',
  'gsafe',
  'health',
  'helmet',
  'hydrogen',
  'landing',
  'lights',
  'limit',
  'link',
  'location',
  'lock',
  'log',
  'missile',
  'navigate',
  'night',
  'oxygen',
  'pad',
  'perf',
  'person',
  'pin',
  'ping',
  'planet',
  'power',
  'powerplants',
  'proximity',
  'pulse',
  'quantum',
  'radiation',
  'safe',
  'settings',
  'ship',
  'signal',
  'target',
  'temperature',
  'unlock',
  'vertical',
  'warn',
  'water',
  'weapons',
};

String _categoryLabel(String raw) => _categoryStyle[raw]?.$1 ?? raw;

String _categoryIcon(String raw) => _categoryStyle[raw]?.$2 ?? 'deck';

/// Persists only the per-ship key order (action ids), never telemetry.
abstract interface class DeckOrderStore {
  Future<List<String>?> read(String key);
  Future<bool> write(String key, List<String> order);
}

class MemoryDeckOrderStore implements DeckOrderStore {
  final Map<String, List<String>> _orders = {};

  @override
  Future<List<String>?> read(String key) async {
    final value = _orders[key];
    return value == null ? null : List<String>.from(value);
  }

  @override
  Future<bool> write(String key, List<String> order) async {
    _orders[key] = List<String>.from(order);
    return true;
  }
}

class PrefsDeckOrderStore implements DeckOrderStore {
  static const _prefix = 'vega.deck.order.v1.';

  @override
  Future<List<String>?> read(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList('$_prefix$key');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(String key, List<String> order) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setStringList('$_prefix$key', order);
    } catch (_) {
      return false;
    }
  }
}

/// Widget tests use synthetic bindings and must never touch system prefs.
DeckOrderStore _defaultStore() =>
    WidgetsBinding.instance.runtimeType == WidgetsFlutterBinding
    ? PrefsDeckOrderStore()
    : MemoryDeckOrderStore();

class DeckCatalog {
  const DeckCatalog({
    required this.feedback,
    required this.labels,
    required this.protectedIds,
  });

  static const empty = DeckCatalog(feedback: {}, labels: {}, protectedIds: {});

  final Map<String, List<String>> feedback;
  final Map<String, String> labels;
  final Set<String> protectedIds;

  bool isProtected(String name) {
    final lower = name.toLowerCase();
    return protectedIds.contains(lower) || _fallbackProtected.contains(lower);
  }

  bool knows(String name) =>
      feedback.containsKey(name) || labels.containsKey(name);

  static DeckCatalog fromJson(Json json) {
    final feedback = <String, List<String>>{};
    final labels = <String, String>{};
    if (json['feedback'] case final Map raw) {
      for (final entry in raw.entries) {
        final value = entry.value;
        if (entry.key is String &&
            value is List &&
            value.length >= 2 &&
            value[0] is String &&
            value[1] is String) {
          feedback[entry.key as String] = [
            value[0] as String,
            value[1] as String,
          ];
        }
      }
    }
    if (json['labels'] case final Map raw) {
      for (final entry in raw.entries) {
        if (entry.key is String && entry.value is String) {
          labels[entry.key as String] = entry.value as String;
        }
      }
    }
    final protectedIds = <String>{};
    if (json['protected'] case final List raw) {
      for (final item in raw) {
        if (item is String) protectedIds.add(item.toLowerCase());
      }
    }
    return DeckCatalog(
      feedback: feedback,
      labels: labels,
      protectedIds: protectedIds,
    );
  }

  static DeckCatalog? _cached;

  static DeckCatalog? get cached => _cached;

  static Future<DeckCatalog> load() {
    final hit = _cached;
    if (hit != null) return SynchronousFuture(hit);
    return _read();
  }

  static Future<DeckCatalog> _read() async {
    final text = await rootBundle.loadString('assets/catalog.json');
    final decoded = jsonDecode(text);
    if (decoded is! Json) throw const FormatException('catalog');
    final catalog = DeckCatalog.fromJson(decoded);
    _cached = catalog;
    return catalog;
  }
}

class DeckAction {
  const DeckAction({
    required this.name,
    required this.category,
    required this.label,
    required this.holdable,
    required this.known,
    required this.isProtected,
    required this.icon,
    required this.status,
    required this.active,
    required this.feedbackLabel,
    required this.feedbackText,
  });

  final String name, category, label, icon, status;
  final bool holdable, known, isProtected;
  final bool? active;
  final String? feedbackLabel, feedbackText;

  bool get unknown => !known && !isProtected;

  static DeckAction parse(Json raw, DeckCatalog catalog, Json state) {
    final name = raw['action_name'] as String;
    final rawCategory = raw['category'];
    final category = rawCategory is String && rawCategory.trim().isNotEmpty
        ? rawCategory.trim()
        : '未分类';
    final holdable = raw['holdable'] == true;
    final feedback = catalog.feedback[name];
    final field = feedback?[1];
    final feedbackLabel = feedback?[0];
    final known = catalog.knows(name);
    final isProtected = catalog.isProtected(name);
    final label = feedbackLabel ?? catalog.labels[name] ?? name;
    final icon = _iconFor(name, field, category);

    if (isProtected) {
      return DeckAction(
        name: name,
        category: category,
        label: label,
        holdable: holdable,
        known: known,
        isProtected: true,
        icon: icon,
        status: '锁定 · 仅游戏内',
        active: null,
        feedbackLabel: feedbackLabel,
        feedbackText: null,
      );
    }
    if (!known) {
      return DeckAction(
        name: name,
        category: category,
        label: label,
        holdable: holdable,
        known: false,
        isProtected: false,
        icon: icon,
        status: '需核对',
        active: null,
        feedbackLabel: feedbackLabel,
        feedbackText: null,
      );
    }
    if (field == null) {
      return DeckAction(
        name: name,
        category: category,
        label: label,
        holdable: holdable,
        known: true,
        isProtected: false,
        icon: icon,
        status: holdable ? '轻触 / 保持' : '单次',
        active: null,
        feedbackLabel: feedbackLabel,
        feedbackText: null,
      );
    }
    if (field == 'ping') {
      return DeckAction(
        name: name,
        category: category,
        label: label,
        holdable: holdable,
        known: true,
        isProtected: false,
        icon: icon,
        status: '单次',
        active: null,
        feedbackLabel: feedbackLabel,
        feedbackText: '— 无对应状态',
      );
    }
    bool? value;
    final switches = state['switches'];
    final power = state['power'];
    if (_switchPowerFields.contains(field)) {
      if (power is Json && power[field] is bool) value = power[field] as bool;
      String text;
      if (value == null) {
        text = '—';
      } else {
        text = value ? '已供电' : '未供电';
      }
      return DeckAction(
        name: name,
        category: category,
        label: label,
        holdable: holdable,
        known: true,
        isProtected: false,
        icon: icon,
        status: text,
        active: value,
        feedbackLabel: feedbackLabel,
        feedbackText: text,
      );
    }
    if (_switchFields.contains(field)) {
      if (switches is Json && switches[field] is bool) {
        value = switches[field] as bool;
      }
      String text;
      if (value == null) {
        text = '—';
      } else if (field == 'gear') {
        text = value ? '放下' : '收起';
      } else if (field == 'doors') {
        text = value ? '打开' : '关闭';
      } else if (field == 'lock') {
        text = value ? '当前已锁' : '当前已解锁';
      } else {
        text = value ? '开启' : '关闭';
      }
      final active = field == 'lock' ? null : value;
      return DeckAction(
        name: name,
        category: category,
        label: label,
        holdable: holdable,
        known: true,
        isProtected: false,
        icon: icon,
        status: text,
        active: active,
        feedbackLabel: feedbackLabel,
        feedbackText: text,
      );
    }
    return DeckAction(
      name: name,
      category: category,
      label: label,
      holdable: holdable,
      known: true,
      isProtected: false,
      icon: icon,
      status: holdable ? '轻触 / 保持' : '单次',
      active: null,
      feedbackLabel: feedbackLabel,
      feedbackText: null,
    );
  }

  static String _iconFor(String name, String? field, String category) {
    if (name == _ejectName) return 'eject';
    if (isProtectedName(name)) {
      return switch (name.toLowerCase()) {
        'v_self_destruct' => 'warn',
        'v_jettison_volatile_cargo' => 'ship',
        'v_emergency_exit' => 'doors',
        _ => 'lock',
      };
    }
    if (field != null) {
      final mapped = _iconAlias[field] ?? field;
      if (_iconExists(mapped)) return mapped;
    }
    final marked = _actionMarks[name];
    if (marked != null) return marked;
    return _categoryIcon(category);
  }

  static bool isProtectedName(String name) =>
      _fallbackProtected.contains(name.toLowerCase());

  static bool _iconExists(String name) => _knownIcons.contains(name);
}

/// Keeps the deck's per-ship order without persisting anything else.
class _DeckOrder {
  _DeckOrder(this.store);
  final DeckOrderStore store;
  final Map<String, List<String>> _cache = {};
  List<String>? get(String key) => _cache[key];

  Future<void> load(String key) async {
    if (_cache.containsKey(key)) return;
    List<String>? saved;
    try {
      saved = await store.read(key);
    } catch (_) {
      saved = null;
    }
    // Never overwrite a swap made while preferences were being read.
    _cache[key] ??= saved ?? [];
  }

  Future<bool> save(String key, List<String> order) async {
    _cache[key] = List<String>.from(order);
    try {
      return await store.write(key, order);
    } catch (_) {
      return false;
    }
  }
}

String _shipKeyOf(ScreenModel model) {
  final raw = (model.frame.state['key'] ?? '').toString().trim();
  if (raw.isEmpty) return 'default';
  return Uri.encodeComponent(raw);
}

String _stateToken(ScreenModel model) {
  final frame = model.frame;
  final s = frame.state;
  return [
    model.deckRevision,
    model.deckState,
    model.pending,
    s['key'],
    s['seated'],
    s['pilot'],
    frame.seated,
  ].join('|');
}

bool _validActionName(String name) =>
    name.isNotEmpty && RegExp(r'^[!-~]+$').hasMatch(name);

class DeckStation extends StatefulWidget {
  const DeckStation({
    super.key,
    required this.model,
    required this.remote,
    required this.motion,
    required this.height,
    this.store,
  });

  final ScreenModel model;
  final bool remote, motion;
  final double height;
  final DeckOrderStore? store;

  @override
  State<DeckStation> createState() => _DeckStationState();
}

class _DeckStationState extends State<DeckStation> with WidgetsBindingObserver {
  late final _DeckOrder _order;
  late final TextEditingController _search;
  DeckCatalog _catalog = DeckCatalog.empty;
  String _query = '';
  String? _category;
  int _page = 0;
  bool _editing = false;
  String? _pick;
  int _editRevision = 0;
  late String _shipKey;
  late String _token;
  late int _revision;

  // One pointer dwell on the separate hold target. Nothing fires on a timer.
  Timer? _holdTimer;
  String? _holdName;
  int? _holdPointer;
  Offset? _holdStart;
  bool _holdArmed = false;
  int _holdRevision = 0;
  String _holdToken = '';
  bool _confirmOpen = false;
  bool _saveFailed = false;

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
    _search = TextEditingController();
    _shipKey = _shipKeyOf(widget.model);
    _token = _stateToken(widget.model);
    _revision = widget.model.deckRevision;
    _loadOrder(_shipKey);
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
  void didUpdateWidget(covariant DeckStation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final model = widget.model;
    final nextToken = _stateToken(model);
    final nextKey = _shipKeyOf(model);
    final revision = model.deckRevision;
    if (nextToken != _token) {
      _token = nextToken;
      _cancelHold(rebuild: false);
      if (_editing &&
          (revision != _editRevision ||
              model.deckState != 'ready' ||
              model.pending)) {
        _editing = false;
        _pick = null;
      }
      if (model.pending) {
        _editing = false;
        _pick = null;
      }
      if (nextKey != _shipKey) {
        _shipKey = nextKey;
        _editing = false;
        _pick = null;
        _page = 0;
        _loadOrder(nextKey);
      } else if (revision != _revision) {
        _page = 0;
        _pick = null;
      }
      _revision = revision;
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
    _search.dispose();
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
        !_editing &&
        revision == m.deckRevision &&
        token == _stateToken(m) &&
        _interactive &&
        !action.isProtected;
  }

  List<DeckAction> _orderedActions(DeckCatalog catalog) {
    final seen = <String>{};
    final roster = <DeckAction>[];
    for (final raw in widget.model.actions) {
      final name = raw['action_name'];
      if (name is! String || !seen.add(name)) continue;
      if (!_validActionName(name)) continue;
      roster.add(DeckAction.parse(raw, catalog, widget.model.frame.state));
    }
    final saved = _order.get(_shipKey);
    if (saved == null || saved.isEmpty) return roster;
    final byName = {for (final a in roster) a.name: a};
    final ordered = <DeckAction>[];
    for (final name in saved) {
      final a = byName.remove(name);
      if (a != null) ordered.add(a);
    }
    for (final a in roster) {
      if (byName.containsKey(a.name)) ordered.add(a);
    }
    return ordered;
  }

  Future<void> _toggleEdit() async {
    _cancelHold();
    if (_editing) {
      setState(() {
        _editing = false;
        _pick = null;
      });
      return;
    }
    final m = widget.model;
    if (m.deckState != 'ready' || m.pending || m.actions.isEmpty) return;
    setState(() {
      _editing = true;
      _pick = null;
      _editRevision = m.deckRevision;
    });
  }

  Future<void> _togglePick(DeckAction action) {
    if (!_editing) return Future.value();
    if (_pick == null) {
      setState(() => _pick = action.name);
      return Future.value();
    }
    if (_pick == action.name) {
      setState(() => _pick = null);
      return Future.value();
    }
    final catalog = _catalog;
    final names = _orderedActions(catalog).map((a) => a.name).toList();
    final a = names.indexOf(_pick!);
    final b = names.indexOf(action.name);
    if (a >= 0 && b >= 0) {
      final swapped = names[a];
      names[a] = names[b];
      names[b] = swapped;
      final key = _shipKey;
      setState(() {
        _pick = null;
        _saveFailed = false;
      });
      return _order.save(key, names).then((ok) {
        if (mounted && key == _shipKey) {
          setState(() => _saveFailed = !ok);
        }
      });
    }
    setState(() => _pick = null);
    return Future.value();
  }

  void _onCardTap(DeckAction action, String renderedToken, bool editing) {
    final m = widget.model;
    if (!mounted || renderedToken != _stateToken(m) || editing != _editing) {
      return;
    }
    if (_editing) {
      unawaited(_togglePick(action));
      return;
    }
    if (!_interactive || action.isProtected) return;
    final revision = m.deckRevision;
    final token = _stateToken(m);
    if (action.unknown) {
      unawaited(_confirmAction(action, 0, revision, token));
    } else {
      unawaited(m.trigger(action.name, 0, revision));
    }
  }

  void _holdDown(DeckAction action, PointerDownEvent event) {
    if (!_interactive || action.isProtected || !action.holdable) return;
    if ((event.buttons & kPrimaryButton) == 0) return;
    _cancelHold(rebuild: _holdArmed);
    final revision = widget.model.deckRevision;
    final token = _stateToken(widget.model);
    _holdName = action.name;
    _holdPointer = event.pointer;
    _holdStart = event.position;
    _holdRevision = revision;
    _holdToken = token;
    _holdArmed = false;
    _holdTimer = Timer(_holdThreshold, () {
      if (!mounted || _holdName != action.name) return;
      if (_holdPointer != event.pointer) return;
      if (!_canSendNow(action, revision, token)) {
        _cancelHold();
        return;
      }
      setState(() => _holdArmed = true);
    });
  }

  void _holdMove(DeckAction action, PointerMoveEvent event) {
    if (_holdName != action.name || _holdPointer != event.pointer) return;
    final start = _holdStart;
    if (start != null && (event.position - start).distance > _holdDistance) {
      _cancelHold();
    }
  }

  void _holdUp(DeckAction action, PointerUpEvent event) {
    if (_holdName != action.name || _holdPointer != event.pointer) return;
    final armed = _holdArmed;
    final revision = _holdRevision;
    final token = _holdToken;
    _cancelHold();
    if (!armed || !_canSendNow(action, revision, token)) return;
    if (action.unknown) {
      unawaited(_confirmAction(action, _holdValue, revision, token));
    } else {
      unawaited(widget.model.trigger(action.name, _holdValue, revision));
    }
  }

  void _holdCancel(DeckAction action, PointerCancelEvent event) {
    if (_holdName == action.name && _holdPointer == event.pointer) {
      _cancelHold();
    }
  }

  void _cancelHold({bool rebuild = true}) {
    final had = _holdName != null || _holdArmed;
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdName = null;
    _holdPointer = null;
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
    await m.trigger(action.name, hold, revision);
  }

  void _onCategoryChanged(String? value) {
    _cancelHold(rebuild: false);
    setState(() {
      _category = value;
      _page = 0;
      _pick = null;
    });
  }

  void _onQueryChanged(String value) {
    _cancelHold(rebuild: false);
    setState(() {
      _query = value;
      _page = 0;
      _pick = null;
    });
  }

  void _changePage(int page) {
    _cancelHold(rebuild: false);
    setState(() => _page = page);
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _category = null;
      _page = 0;
      _pick = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final model = widget.model;
        final media = MediaQuery.sizeOf(context);
        final w = media.width, h = media.height;
        final viewWidth = box.maxWidth;
        final catalog = _catalog;
        final state = model.deckState;
        final showList = state == 'ready' || state == 'readonly';
        final actions = showList
            ? _orderedActions(catalog)
            : const <DeckAction>[];
        final showReadonlyHint = state == 'readonly' && actions.isNotEmpty;
        final counts = <String, int>{};
        for (final a in actions) {
          counts[a.category] = (counts[a.category] ?? 0) + 1;
        }
        final effectiveCategory =
            _category != null && counts.containsKey(_category)
            ? _category
            : null;
        final query = _query.trim().toLowerCase();
        final filtered = actions
            .where(
              (a) =>
                  (effectiveCategory == null ||
                      a.category == effectiveCategory) &&
                  (query.isEmpty ||
                      a.label.toLowerCase().contains(query) ||
                      a.name.toLowerCase().contains(query)),
            )
            .toList();
        final pages = filtered.isEmpty
            ? 1
            : ((filtered.length + _pageSize - 1) ~/ _pageSize);
        final page = _page.clamp(0, pages - 1);
        final visible = filtered
            .skip(page * _pageSize)
            .take(_pageSize)
            .toList();
        final positions = {
          for (var i = 0; i < actions.length; i++) actions[i].name: i,
        };

        final interactive = _interactive;
        final editing = _editing && state == 'ready' && !model.pending;

        final wide = w >= 1020 && h > 520;
        final short = h <= 520;
        final phone = w <= 680 || short;
        final cols = wide
            ? 4
            : phone
            ? (short && w >= 600 ? 4 : 2)
            : (w <= 815 ? 3 : 4);
        final gap = phone ? 8.0 : 10.0;
        final minCard = wide ? 141.0 : (phone ? 134.0 : 146.0);
        final cardHeight = wide ? null : (phone ? 142.0 : 148.0);

        final stripH = w < 760 && model.slots.length > 4
            ? 100.0
            : (model.frame.alarms.isNotEmpty && w > 680 ? 50.0 : 62.0);
        const vertical = 7.0;
        const toolbarH = 44.0;
        final toolbarGap = wide ? 11.0 : 10.0;
        final pagerH = pages > 1 ? 40.0 : 0.0;
        final pagerGap = pages > 1 ? 6.0 : 0.0;
        const stripGap = 10.0;
        final compactReceiptH = phone ? 56.0 : 76.0;
        final railBelowH = !wide && !phone ? 370.0 : 0.0;
        final topReceiptH = phone ? compactReceiptH + 10.0 : 0.0;
        final belowRailGap = !wide && !phone && actions.isNotEmpty ? 14.0 : 0.0;
        final readonlyH = showReadonlyHint && wide ? 44.0 : 0.0;
        final orderErrorH = _saveFailed ? 22.0 : 0.0;

        final rows = showList && filtered.isNotEmpty
            ? ((filtered.length < _pageSize ? filtered.length : _pageSize) /
                      cols)
                  .ceil()
            : 0;
        final minGridH = rows <= 0
            ? (phone ? 260.0 : 300.0)
            : rows * minCard + (rows - 1) * gap;
        final fixed =
            vertical * 2 +
            topReceiptH +
            toolbarH +
            toolbarGap +
            orderErrorH +
            readonlyH +
            pagerH +
            pagerGap +
            belowRailGap +
            railBelowH +
            stripGap +
            stripH;

        double? totalHeight;
        double? cardH;
        double gridAreaH = 0;
        if (wide) {
          totalHeight = widget.height > fixed + minGridH
              ? widget.height
              : fixed + minGridH;
          gridAreaH = totalHeight - fixed;
          if (rows > 0) {
            cardH = ((gridAreaH - (rows - 1) * gap) / rows).clamp(
              minCard,
              220.0,
            );
          }
        } else if (showList && filtered.isNotEmpty) {
          cardH = cardHeight;
          gridAreaH = rows * (cardHeight ?? minCard) + (rows - 1) * gap;
        } else {
          gridAreaH = phone ? 260.0 : 300.0;
        }

        final orderError = _saveFailed
            ? Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    glyph('warn', 15, warn),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '布局未保存 · 仅本次排列生效',
                        key: const Key('deck-order-error'),
                        style: type(13, warn),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              )
            : const SizedBox.shrink();
        final toolbar = _DeckToolbar(
          actionsCount: showList && filtered.isNotEmpty
              ? filtered.length
              : (showList && actions.isNotEmpty ? filtered.length : null),
          label: effectiveCategory == null
              ? '全部分类'
              : _categoryLabel(effectiveCategory),
          counts: counts,
          selected: effectiveCategory,
          query: _query,
          controller: _search,
          phone: phone,
          showCount: !phone,
          editing: editing,
          canEdit:
              state == 'ready' &&
              !model.pending &&
              actions.isNotEmpty &&
              interactive,
          onCategory: _onCategoryChanged,
          onQuery: _onQueryChanged,
          onClearQuery: () {
            _search.clear();
            _onQueryChanged('');
          },
          onEdit: () => unawaited(_toggleEdit()),
        );

        final pager = pages > 1
            ? _Pager(
                page: page,
                pages: pages,
                onPrev: page > 0 ? () => _changePage(page - 1) : null,
                onNext: page + 1 < pages ? () => _changePage(page + 1) : null,
              )
            : const SizedBox.shrink();

        // Replacing the keyed gesture recognizers cancels a down on an old seat.
        // Keyboard and accessibility activations have no pointer down of their own.
        final renderedToken = _stateToken(model);
        final grid = showList && filtered.isNotEmpty
            ? _DeckGrid(
                items: visible,
                cols: cols,
                cardHeight: cardH ?? minCard,
                gap: gap,
                positions: positions,
                model: model,
                viewportHeight: h,
                editing: editing,
                pick: _pick,
                armedName: _holdArmed ? _holdName : null,
                interactive: interactive,
                onTap: (action) => _onCardTap(action, renderedToken, editing),
                onHoldDown: _holdDown,
                onHoldMove: _holdMove,
                onHoldUp: _holdUp,
                onHoldCancel: _holdCancel,
              )
            : null;

        final blank = !showList
            ? _blankFor(state)
            : (actions.isEmpty
                  ? _blankFor(state == 'readonly' ? 'readonly' : 'empty')
                  : (filtered.isEmpty
                        ? _Blank(
                            icon: 'deck',
                            title: '没有匹配的动作',
                            detail: '清除筛选以查看完整清单。',
                            action: TextButton(
                              key: const Key('deck-clear-filter'),
                              onPressed: _clearFilters,
                              style: TextButton.styleFrom(
                                backgroundColor: _toolbarFill,
                                foregroundColor: ink,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                ),
                                minimumSize: const Size(44, 44),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                              child: Text('清除筛选', style: type(14, ink)),
                            ),
                          )
                        : null));

        final feedbackRows = _feedbackRows(actions);
        final receipt = _ReceiptCard(
          model: model,
          editing: editing,
          motion: widget.motion,
          compact: phone,
        );

        Widget leftColumn({required double gridHeight}) {
          final children = <Widget>[
            toolbar,
            if (_saveFailed) orderError,
            SizedBox(height: toolbarGap),
            if (pages > 1) ...[
              SizedBox(height: pagerH, child: pager),
              SizedBox(height: pagerGap),
            ],
            if (showReadonlyHint) ...[
              _ReadonlyHint(compact: phone),
              SizedBox(height: 8),
            ],
            SizedBox(
              height: gridHeight,
              child: grid == null
                  ? Center(child: blank ?? const SizedBox.shrink())
                  : KeyedSubtree(
                      key: ValueKey((renderedToken, editing)),
                      child: Align(alignment: Alignment.topCenter, child: grid),
                    ),
            ),
          ];
          return Column(mainAxisSize: MainAxisSize.min, children: children);
        }

        final rail = _Rail(
          model: model,
          remote: widget.remote,
          receipt: receipt,
          rows: feedbackRows,
          lastAction: model.lastAction,
        );

        Widget body;
        if (wide) {
          final railW = (viewWidth * 0.2384).clamp(244.0, 378.0);
          final railGap = (viewWidth * 0.0249).clamp(16.0, 34.0);
          final contentHeight = totalHeight! - vertical * 2 - stripGap - stripH;
          body = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: contentHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: leftColumn(gridHeight: gridAreaH)),
                    SizedBox(width: railGap),
                    SizedBox(width: railW, child: rail),
                  ],
                ),
              ),
              const SizedBox(height: stripGap),
              StatusStrip(model),
            ],
          );
        } else if (phone) {
          body = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              receipt,
              const SizedBox(height: 10),
              toolbar,
              if (_saveFailed) orderError,
              SizedBox(height: toolbarGap),
              if (pages > 1) ...[
                SizedBox(height: pagerH, child: pager),
                SizedBox(height: pagerGap),
              ],
              if (showReadonlyHint) ...[
                _ReadonlyHint(compact: true),
                const SizedBox(height: 8),
              ],
              SizedBox(
                height: gridAreaH,
                child: grid == null
                    ? Center(child: blank ?? const SizedBox.shrink())
                    : Align(alignment: Alignment.topCenter, child: grid),
              ),
              const SizedBox(height: stripGap),
              StatusStrip(model),
            ],
          );
        } else {
          body = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              toolbar,
              if (_saveFailed) orderError,
              SizedBox(height: toolbarGap),
              if (pages > 1) ...[
                SizedBox(height: pagerH, child: pager),
                SizedBox(height: pagerGap),
              ],
              if (showReadonlyHint) ...[
                const _ReadonlyHint(compact: false),
                const SizedBox(height: 8),
              ],
              SizedBox(
                height: gridAreaH,
                child: grid == null
                    ? Center(child: blank ?? const SizedBox.shrink())
                    : Align(alignment: Alignment.topCenter, child: grid),
              ),
              if (actions.isNotEmpty) ...[const SizedBox(height: 14), rail],
              const SizedBox(height: stripGap),
              StatusStrip(model),
            ],
          );
        }

        return SizedBox(
          height: wide ? totalHeight : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: vertical),
            child: body,
          ),
        );
      },
    );
  }

  Widget _blankFor(String state) => _Blank(
    icon: switch (state) {
      'locked' => 'lock',
      'failed' => 'warn',
      _ => 'deck',
    },
    title: switch (state) {
      'locked' => '已锁定 · ${_seatLabel(widget.model)}',
      'loading' => '正在核对动作…',
      'failed' => '清单读取失败',
      'empty' => '游戏未列出动作',
      'readonly' => '只读浏览',
      _ => '正在核对动作…',
    },
    detail: switch (state) {
      'locked' => '回到驾驶席，等新帧和动作清单核对完成。',
      'failed' => '请检查连接和 Game Telemetry Actions，等待新清单。',
      'loading' => '等待当前座位的可用动作清单。',
      'empty' => '请检查所在座位及游戏允许的操作。',
      'readonly' =>
        widget.remote ? '请在电脑主动连接游戏，重新配对并允许本屏操控。' : '自动恢复仅可查看。请断开后主动连接游戏。',
      _ => '等待游戏返回动作清单。',
    },
  );

  List<DeckAction> _feedbackRows(List<DeckAction> actions) {
    final byName = {for (final a in actions) a.name: a};
    final picked = <DeckAction>[];
    final used = <String>{};
    for (final name in _feedbackPriority) {
      final a = byName[name];
      if (a != null &&
          a.feedbackLabel != null &&
          a.feedbackText != null &&
          !a.isProtected &&
          used.add(a.name)) {
        picked.add(a);
        if (picked.length == 3) break;
      }
    }
    if (picked.length < 3) {
      for (final a in actions) {
        if (picked.length == 3) break;
        if (a.feedbackLabel != null &&
            a.feedbackText != null &&
            !a.isProtected &&
            used.add(a.name)) {
          picked.add(a);
        }
      }
    }
    return picked;
  }
}

String _seatLabel(ScreenModel model) {
  final s = model.frame.state;
  if (s['seated'] != true) {
    return switch (s['movement']) {
      1 => '步行',
      2 => '舱外活动',
      _ => '离座',
    };
  }
  if (s['pilot'] != true) return '非驾驶席';
  return '驾驶席';
}

class _DeckToolbar extends StatelessWidget {
  const _DeckToolbar({
    required this.actionsCount,
    required this.label,
    required this.counts,
    required this.selected,
    required this.query,
    required this.controller,
    required this.phone,
    required this.showCount,
    required this.editing,
    required this.canEdit,
    required this.onCategory,
    required this.onQuery,
    required this.onClearQuery,
    required this.onEdit,
  });

  final int? actionsCount;
  final String label;
  final Map<String, int> counts;
  final String? selected, query;
  final TextEditingController controller;
  final bool phone, showCount, editing, canEdit;
  final ValueChanged<String?> onCategory;
  final ValueChanged<String> onQuery;
  final VoidCallback onClearQuery, onEdit;

  @override
  Widget build(BuildContext context) {
    final gap = phone ? 6.0 : 12.0;
    final textMax = phone ? 62.0 : 76.0;
    final category = PopupMenuButton<String>(
      key: const Key('deck-category'),
      tooltip: '按游戏分类',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      color: const Color(0xff102027),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (value) => onCategory(value.isEmpty ? null : value),
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          key: const Key('deck-cat-all'),
          value: '',
          height: 40,
          child: Text(
            '全部分类 · ${counts.values.fold(0, (a, b) => a + b)}',
            style: type(14, ink),
          ),
        ),
        for (final entry in counts.entries)
          PopupMenuItem<String>(
            key: Key('deck-cat-${entry.key}'),
            value: entry.key,
            height: 40,
            child: Text(
              '${_categoryLabel(entry.key)} · ${entry.value}',
              style: type(14, ink),
            ),
          ),
      ],
      child: Container(
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 12),
        decoration: BoxDecoration(
          color: _toolbarFill,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: textMax),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: type(15, ink)),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.expand_more, size: phone ? 16 : 18, color: ink),
          ],
        ),
      ),
    );

    final search = SizedBox(
      height: 44,
      child: TextField(
        key: const Key('deck-search'),
        controller: controller,
        onChanged: onQuery,
        style: type(15, ink),
        cursorColor: ice,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索动作或 ID',
          hintStyle: type(15, dim),
          hintMaxLines: 1,
          filled: true,
          fillColor: _toolbarFill,
          isDense: true,
          contentPadding: EdgeInsets.fromLTRB(
            phone ? 12 : 16,
            12,
            query == null || query!.isEmpty ? (phone ? 12 : 16) : 4,
            12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: const BorderSide(color: ice, width: 1.5),
          ),
          suffixIcon: query == null || query!.isEmpty
              ? null
              : IconButton(
                  key: const Key('deck-search-clear'),
                  tooltip: '清除搜索',
                  onPressed: onClearQuery,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  icon: const Icon(Icons.close, size: 18, color: dim),
                ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 36,
          ),
        ),
      ),
    );

    final edit = SizedBox(
      height: 44,
      child: TextButton(
        key: const Key('deck-edit'),
        onPressed: canEdit ? onEdit : null,
        style: TextButton.styleFrom(
          backgroundColor: editing ? const Color(0xff1e4143) : _toolbarFill,
          foregroundColor: editing ? ice : ink,
          disabledForegroundColor: dim,
          disabledBackgroundColor: _toolbarFill,
          padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 14),
          minimumSize: const Size(0, 44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        child: Text(
          editing ? '结束排序' : '调整顺序',
          style: type(15, editing ? ice : ink),
        ),
      ),
    );

    return SizedBox(
      height: 44,
      child: Row(
        children: [
          category,
          SizedBox(width: gap),
          Expanded(child: search),
          if (showCount) ...[
            SizedBox(width: gap),
            Text(
              actionsCount == null ? '—' : '$actionsCount 项',
              key: const Key('deck-count'),
              style: type(14, dim),
            ),
          ],
          SizedBox(width: gap),
          edit,
        ],
      ),
    );
  }
}

class _Pager extends StatelessWidget {
  const _Pager({
    required this.page,
    required this.pages,
    required this.onPrev,
    required this.onNext,
  });

  final int page, pages;
  final VoidCallback? onPrev, onNext;

  @override
  Widget build(BuildContext context) {
    Widget button(Key key, IconData icon, VoidCallback? onTap) => SizedBox(
      width: 44,
      height: 36,
      child: TextButton(
        key: key,
        onPressed: onTap,
        style: TextButton.styleFrom(
          backgroundColor: _toolbarFill,
          foregroundColor: ink,
          disabledForegroundColor: dim,
          disabledBackgroundColor: const Color(0xff172a31),
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        child: Icon(icon, size: 20),
      ),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        button(const Key('deck-prev'), Icons.chevron_left, onPrev),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            '${page + 1} / $pages 页',
            key: const Key('deck-page'),
            style: type(13, dim),
          ),
        ),
        button(const Key('deck-next'), Icons.chevron_right, onNext),
        const SizedBox(width: 2),
      ],
    );
  }
}

class _ReadonlyHint extends StatelessWidget {
  const _ReadonlyHint({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    height: 36,
    padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
    decoration: BoxDecoration(
      color: const Color(0xff12202c),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      children: [
        glyph('lock', 16, dim),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '只读浏览 · 当前连接不能发送游戏动作',
            style: type(13, dim),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );
}

class _DeckGrid extends StatelessWidget {
  const _DeckGrid({
    required this.items,
    required this.cols,
    required this.cardHeight,
    required this.gap,
    required this.positions,
    required this.model,
    required this.viewportHeight,
    required this.editing,
    required this.pick,
    required this.armedName,
    required this.interactive,
    required this.onTap,
    required this.onHoldDown,
    required this.onHoldMove,
    required this.onHoldUp,
    required this.onHoldCancel,
  });

  final List<DeckAction> items;
  final int cols;
  final double cardHeight, gap, viewportHeight;
  final Map<String, int> positions;
  final ScreenModel model;
  final bool editing, interactive;
  final String? pick, armedName;
  final ValueChanged<DeckAction> onTap;
  final void Function(DeckAction, PointerDownEvent) onHoldDown;
  final void Function(DeckAction, PointerMoveEvent) onHoldMove;
  final void Function(DeckAction, PointerUpEvent) onHoldUp;
  final void Function(DeckAction, PointerCancelEvent) onHoldCancel;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final width = (box.maxWidth - gap * (cols - 1)) / cols;
      final rows = (items.length / cols).ceil();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var r = 0; r < rows; r++)
            Padding(
              padding: EdgeInsets.only(bottom: r == rows - 1 ? 0 : gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var c = 0; c < cols; c++)
                    Padding(
                      padding: EdgeInsets.only(right: c == cols - 1 ? 0 : gap),
                      child: SizedBox(
                        width: width,
                        height: cardHeight,
                        child: r * cols + c < items.length
                            ? _ActionCard(
                                key: ValueKey(items[r * cols + c].name),
                                action: items[r * cols + c],
                                number:
                                    (positions[items[r * cols + c].name] ?? 0) +
                                    1,
                                viewportHeight: viewportHeight,
                                editing: editing,
                                picked: pick == items[r * cols + c].name,
                                armed: armedName == items[r * cols + c].name,
                                ready:
                                    model.deckState == 'ready' &&
                                    !model.pending,
                                interactive: interactive,
                                onTap: onTap,
                                onHoldDown: onHoldDown,
                                onHoldMove: onHoldMove,
                                onHoldUp: onHoldUp,
                                onHoldCancel: onHoldCancel,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _ActionCard extends StatefulWidget {
  const _ActionCard({
    super.key,
    required this.action,
    required this.number,
    required this.viewportHeight,
    required this.editing,
    required this.picked,
    required this.armed,
    required this.ready,
    required this.interactive,
    required this.onTap,
    required this.onHoldDown,
    required this.onHoldMove,
    required this.onHoldUp,
    required this.onHoldCancel,
  });

  final DeckAction action;
  final int number;
  final double viewportHeight;
  final bool editing, picked, armed, ready, interactive;
  final ValueChanged<DeckAction> onTap;
  final void Function(DeckAction, PointerDownEvent) onHoldDown;
  final void Function(DeckAction, PointerMoveEvent) onHoldMove;
  final void Function(DeckAction, PointerUpEvent) onHoldUp;
  final void Function(DeckAction, PointerCancelEvent) onHoldCancel;

  @override
  State<_ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<_ActionCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final number = widget.number;
    final viewportHeight = widget.viewportHeight;
    final editing = widget.editing;
    final picked = widget.picked;
    final armed = widget.armed;
    final ready = widget.ready;
    final interactive = widget.interactive;
    final onHoldDown = widget.onHoldDown;
    final onHoldMove = widget.onHoldMove;
    final onHoldUp = widget.onHoldUp;
    final onHoldCancel = widget.onHoldCancel;
    final onTap = widget.onTap;
    final focused =
        _focused &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final protected = action.isProtected;
    final unknown = action.unknown;
    final live = action.active == true;
    final showHold = action.holdable && !protected && !editing;
    final showHoldSlot = showHold;
    final compactHold = showHold && !unknown && viewportHeight <= 850;
    final canTap = editing ? ready : ready && interactive && !protected;

    final Color border = armed || picked
        ? warn
        : focused
        ? ice
        : Colors.transparent;
    final Decoration decoration = protected
        ? BoxDecoration(
            color: _cardLocked,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2),
          )
        : BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: live
                  ? const [_cardTopLive, _cardBottomLive]
                  : const [_cardTop, _cardBottom],
              stops: const [0, .7],
            ),
            boxShadow: const [
              BoxShadow(color: Color(0xff03080c), offset: Offset(0, 3)),
            ],
          );

    final titleColor = protected ? dim : ink;
    final statusColor = editing
        ? (picked ? warn : dim)
        : protected
        ? dim
        : unknown
        ? warn
        : live
        ? _liveText
        : dim;
    final statusText = editing ? (picked ? '已选择' : '选中换位') : action.status;
    final iconColor = protected
        ? const Color(0xff829ba9)
        : live
        ? good
        : ice;

    final isHoldFace = showHoldSlot;
    final iconSize = isHoldFace ? 24.0 : 38.0;
    final titleSize = isHoldFace ? 16.0 : 18.0;
    final showStatus = editing || !compactHold;
    final face = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: iconSize,
          height: iconSize,
          child: _ActionIcon(action: action, size: iconSize, color: iconColor),
        ),
        SizedBox(height: isHoldFace ? (showStatus ? 8 : 10) : 10),
        SizedBox(
          height: isHoldFace ? 20 : 22,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              action.label,
              maxLines: 1,
              style: type(titleSize, titleColor).copyWith(letterSpacing: .6),
            ),
          ),
        ),
        if (showStatus) ...[
          SizedBox(height: isHoldFace ? 6 : 10),
          SizedBox(
            height: 16,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                statusText,
                maxLines: 1,
                style: type(13, statusColor),
              ),
            ),
          ),
        ],
      ],
    );

    final cardFace = Focus(
      canRequestFocus: canTap,
      onFocusChange: (value) {
        if (mounted && _focused != value) setState(() => _focused = value);
      },
      onKeyEvent: (node, event) {
        final isKey =
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter ||
            event.logicalKey == LogicalKeyboardKey.space;
        if (!isKey) return KeyEventResult.ignored;
        if (event is KeyDownEvent) {
          if (canTap) onTap(action);
          return KeyEventResult.handled;
        }
        // KeyRepeatEvent and KeyUpEvent are consumed without sending again.
        return KeyEventResult.handled;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canTap ? () => onTap(action) : null,
        child: Semantics(
          button: true,
          enabled: canTap,
          selected: picked,
          label: editing
              ? '${action.label} · $statusText'
              : '${action.label} · $statusText · ${action.name}',
          child: Padding(
            padding: EdgeInsets.only(top: isHoldFace ? 0 : 6),
            child: Center(child: face),
          ),
        ),
      ),
    );

    return Semantics(
      container: true,
      child: Container(
        key: Key('deck-card-${action.name}'),
        decoration: decoration,
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned(
              top: 11,
              left: 18,
              child: Text(
                '${number < 10 ? '0' : ''}$number',
                style: type(12, dim),
              ),
            ),
            Positioned(
              top: 17,
              right: 19,
              child: Container(
                key: Key('deck-indicator-${action.name}'),
                width: protected ? 6 : 16,
                height: protected ? 6 : 5,
                decoration: BoxDecoration(
                  color: protected
                      ? _cardLockedDot
                      : live
                      ? good
                      : blue,
                  borderRadius: BorderRadius.circular(protected ? 3 : 2.5),
                ),
              ),
            ),
            Column(
              children: [
                Expanded(child: cardFace),
                if (showHold)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
                    child: SizedBox(
                      height: 48,
                      child: _HoldTarget(
                        action: action,
                        armed: armed,
                        enabled: interactive && ready && !picked,
                        onDown: onHoldDown,
                        onMove: onHoldMove,
                        onUp: onHoldUp,
                        onCancel: onHoldCancel,
                      ),
                    ),
                  )
                else if (showHoldSlot)
                  const SizedBox(height: 52),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.action,
    required this.size,
    required this.color,
  });

  final DeckAction action;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (action.icon == 'eject') {
      return SvgPicture.string(
        _ejectSvg,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        excludeFromSemantics: true,
      );
    }
    return glyph(action.icon, size, color);
  }
}

const _ejectSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" '
    'stroke="#ffffff" stroke-width="1.7" stroke-linecap="round" '
    'stroke-linejoin="round"><path d="M4 15v5h16v-5"/>'
    '<path d="M12 16V4m-5 5 5-5 5 5"/></svg>';

class _HoldTarget extends StatelessWidget {
  const _HoldTarget({
    required this.action,
    required this.armed,
    required this.enabled,
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
  });

  final DeckAction action;
  final bool armed, enabled;
  final void Function(DeckAction, PointerDownEvent) onDown;
  final void Function(DeckAction, PointerMoveEvent) onMove;
  final void Function(DeckAction, PointerUpEvent) onUp;
  final void Function(DeckAction, PointerCancelEvent) onCancel;

  @override
  Widget build(BuildContext context) {
    final text = armed ? '松开保持 0.8 秒' : '保持 0.8 秒';
    final content = Opacity(
      opacity: enabled ? 1 : .55,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: armed ? const Color(0xff2a3b35) : _holdFill,
          borderRadius: BorderRadius.circular(12),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text, style: type(14, armed ? warn : ice), maxLines: 1),
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: '${action.label} · $text',
      child: Listener(
        key: Key('deck-hold-${action.name}'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: enabled ? (e) => onDown(action, e) : null,
        onPointerMove: enabled ? (e) => onMove(action, e) : null,
        onPointerUp: enabled ? (e) => onUp(action, e) : null,
        onPointerCancel: enabled ? (e) => onCancel(action, e) : null,
        child: content,
      ),
    );
  }
}

class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({
    required this.model,
    required this.editing,
    required this.motion,
    required this.compact,
  });

  final ScreenModel model;
  final bool editing, motion, compact;

  @override
  Widget build(BuildContext context) {
    final pending = model.pending && !editing;
    final title = editing
        ? '依次点两键互换'
        : pending
        ? '处理中'
        : model.receipt.isNotEmpty
        ? model.receipt
        : '等待手动操作';
    final note = editing ? '只改本船布局，不触发动作。' : '回执不代表状态改变 · 不自动重试';
    final indicator = pending
        ? (motion
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: ice,
                    backgroundColor: track,
                  ),
                )
              : Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: ice, width: 2),
                  ),
                ))
        : null;
    return Container(
      key: const Key('deck-receipt'),
      constraints: BoxConstraints(minHeight: compact ? 56 : 76),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 14,
        vertical: compact ? 8 : 14,
      ),
      decoration: BoxDecoration(
        color: _plate,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (indicator != null) ...[indicator, const SizedBox(width: 8)],
              Expanded(
                child: Text(
                  title,
                  key: const Key('deck-receipt-title'),
                  style: type(compact ? 15 : 16, ink),
                  maxLines: compact ? 2 : 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 3 : 6),
          Text(note, style: type(13, dim)),
        ],
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.model,
    required this.remote,
    required this.receipt,
    required this.rows,
    required this.lastAction,
  });

  final ScreenModel model;
  final bool remote;
  final Widget receipt;
  final List<DeckAction> rows;
  final String? lastAction;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Cap(icon: 'deck', label: '动作回执', trailing: remote ? '远端' : '本机'),
      const SizedBox(height: 18),
      receipt,
      const SizedBox(height: 16),
      const _Cap(icon: 'flight', label: '遥测反馈', trailing: 'LIVE'),
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Text('尚无对应遥测', style: type(13, dim)),
        )
      else
        for (final row in rows)
          SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    row.feedbackLabel ?? row.label,
                    style: type(15, row.name == lastAction ? ice : dim),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        row.feedbackText ?? '—',
                        style: type(15, row.name == lastAction ? ice : ink),
                        maxLines: 1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      const SizedBox(height: 12),
      Text(
        '只显示游戏返回的动作。若游戏拒绝操作，请检查 '
        'Game Telemetry Actions 和当前座位。',
        style: type(13, dim).copyWith(height: 1.55),
      ),
    ],
  );
}

class _Cap extends StatelessWidget {
  const _Cap({required this.icon, required this.label, required this.trailing});

  final String icon, label, trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 38,
    child: Stack(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              glyph(icon, 20, ice),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: type(16, ink).copyWith(letterSpacing: .7),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(trailing, style: type(12, dim).copyWith(letterSpacing: .8)),
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(height: 1, color: _line),
        ),
        Positioned(
          left: 0,
          bottom: 0,
          child: Container(width: 24, height: 2, color: ice),
        ),
      ],
    ),
  );
}

class _Blank extends StatelessWidget {
  const _Blank({
    required this.icon,
    required this.title,
    required this.detail,
    this.action,
  });

  final String icon, title, detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        glyph(icon, 34, dim),
        const SizedBox(height: 14),
        Text(
          title,
          style: type(19, ink),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
        Text(detail, style: type(14, dim), textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    ),
  );
}

class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({
    required this.model,
    required this.action,
    required this.hold,
    required this.revision,
    required this.token,
  });

  final ScreenModel model;
  final DeckAction action;
  final int hold, revision;
  final String token;

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_onModel);
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    super.dispose();
  }

  bool get _stillValid {
    final m = widget.model;
    return m.deckRevision == widget.revision &&
        m.deckState == 'ready' &&
        !m.pending &&
        _stateToken(m) == widget.token;
  }

  void _onModel() {
    if (!_closing && mounted && !_stillValid) _dismiss();
  }

  void _dismiss() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop(false);
  }

  void _confirm() {
    if (_closing) return;
    if (!_stillValid) {
      _dismiss();
      return;
    }
    _closing = true;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    return Dialog(
      key: const Key('deck-confirm'),
      backgroundColor: const Color(0xff102027),
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  glyph('warn', 24, warn),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '核对未知动作',
                      style: type(20, ink).copyWith(letterSpacing: .5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '该动作不在内置名称清单中。发送前请核对原始 ID、分类与保持方式。',
                style: type(14, dim).copyWith(height: 1.6),
              ),
              const SizedBox(height: 18),
              _ConfirmRow(label: '动作 ID', value: action.name, strong: true),
              _ConfirmRow(label: '分类', value: action.category),
              _ConfirmRow(
                label: '方式',
                value: widget.hold == _holdValue ? '保持 0.8 秒' : '单次',
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('deck-confirm-cancel'),
                    onPressed: _dismiss,
                    style: TextButton.styleFrom(
                      foregroundColor: ink,
                      backgroundColor: _toolbarFill,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      minimumSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                      ),
                    ),
                    child: Text('取消', style: type(14, ink)),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    key: const Key('deck-confirm-send'),
                    onPressed: _confirm,
                    style: FilledButton.styleFrom(
                      backgroundColor: ice,
                      foregroundColor: night,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      minimumSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                      ),
                    ),
                    child: Text('发送动作', style: type(14, night)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConfirmRow extends StatelessWidget {
  const _ConfirmRow({
    required this.label,
    required this.value,
    this.strong = false,
  });

  final String label, value;
  final bool strong;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: _line)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 72, child: Text(label, style: type(13, dim))),
        Expanded(child: Text(value, style: type(15, strong ? ice : ink))),
      ],
    ),
  );
}
