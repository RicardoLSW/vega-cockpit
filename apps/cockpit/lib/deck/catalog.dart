part of '../deck.dart';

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

    final circuit = circuits.containsKey(field);
    final labels = switches[field];
    bool? active;
    String? feedbackText;
    String status;
    if (isProtected) {
      status = '锁定 · 仅游戏内';
    } else if (!known) {
      status = '需核对';
    } else if (field == 'ping') {
      status = '单次';
      feedbackText = '— 无对应状态';
    } else if (circuit || labels != null) {
      final values = state[circuit ? 'power' : 'switches'];
      final value = values is Json ? values[field] : null;
      if (value is! bool) {
        status = '—';
      } else if (field == 'lock') {
        status = value ? '当前已锁' : '当前已解锁';
      } else {
        active = value;
        status = circuit
            ? (value ? '已供电' : '未供电')
            : (value ? labels!.$2 : labels!.$3);
      }
      feedbackText = status;
    } else {
      status = holdable ? '轻触 / 保持' : '单次';
    }
    return DeckAction(
      name: name,
      category: category,
      label: label,
      holdable: holdable,
      known: known,
      isProtected: isProtected,
      icon: icon,
      status: status,
      active: active,
      feedbackLabel: feedbackLabel,
      feedbackText: feedbackText,
    );
  }

  static String _iconFor(String name, String? field, String category) {
    if (name == _ejectName) return 'eject';
    if (_fallbackProtected.contains(name.toLowerCase())) {
      return switch (name.toLowerCase()) {
        'v_self_destruct' => 'warn',
        'v_jettison_volatile_cargo' => 'ship',
        'v_emergency_exit' => 'doors',
        _ => 'lock',
      };
    }
    return _actionMarks[name] ??
        circuits[field]?.$2 ??
        (field != null && switches.containsKey(field)
            ? field
            : _categoryIcon(category));
  }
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
