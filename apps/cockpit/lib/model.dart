import 'package:flutter/foundation.dart';

import 'live.dart';
import 'reminders.dart';
export 'live.dart';

abstract interface class LocalHost {
  Future<dynamic> request(String op, [Json args = const {}]);
  Future<void> quit();
  void summary(String text);
}

class LinkError implements Exception {
  const LinkError(this.reason);
  final String reason;
}

const stations = {
  'flight': '驾驶舱',
  'combat': '战斗',
  'engineering': '工程',
  'perf': '性能',
};
const links = {
  'connecting': '正在连接游戏',
  'connected': '实时',
  'stale': '遥测断流 · 等待重连',
  'limited': '连接限频 · 等待重连',
  'disconnected': '连接中断 · 正在重连',
  'reconnecting': '正在重连',
  'unauthenticated': '口令失效 · 请重新输入游戏遥测口令',
  'incompatible': '协议不兼容 · 请核对 SDK 版本',
};

double shortArc(double from, double to) => (to - from + 180) % 360 - 180;
String reading(Object? value, {int digits = 0, String unit = ''}) =>
    value is num && value.isFinite
    ? '${value.toStringAsFixed(digits)}$unit'
    : '—';
(String, String) travelDistance(num? metres) {
  if (metres == null || !metres.isFinite || metres < 0) return ('—', '');
  // Round in tenths before promoting the unit (1,150 m → 1.2 Km).
  final (metresPerTenth, unit) = switch (metres) {
    >= 1e9 => (1e8, 'Gm'),
    >= 1e6 => (1e5, 'Mm'),
    _ => (1e2, 'Km'),
  };
  final tenths = (metres / metresPerTenth).round();
  if (tenths == 10000 && unit != 'Gm') {
    return ('1.0', unit == 'Km' ? 'Mm' : 'Gm');
  }
  return ((tenths / 10).toStringAsFixed(1), unit);
}

String clock(num? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0) return '—';
  final s = seconds.ceil();
  return [
    s ~/ 3600,
    s ~/ 60 % 60,
    s % 60,
  ].map((v) => '$v'.padLeft(2, '0')).join(':');
}

String localStamp(Object? value, {bool date = false}) {
  if (value is! int || value.abs() > 8640000000000000) return '—';
  final at = DateTime.fromMillisecondsSinceEpoch(value);
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${date ? '${at.year}-${pad(at.month)}-${pad(at.day)} ' : ''}${pad(at.hour)}:${pad(at.minute)}:${pad(at.second)}';
}

/// Complete Rust snapshots, never incremental patches. No derived warnings here.
class Frame {
  const Frame(
    this.message, [
    this.state = const {},
    this.alarms = const [],
    this.view = 'flight',
  ]) : linkHint = null;
  const Frame._link(this.message, this.linkHint)
    : state = const {},
      alarms = const [],
      view = 'flight';
  final String message, view;
  final String? linkHint;
  final Json state;
  final List<String> alarms;
  bool get seated => state['seated'] == true;

  // The SDK can supply a shard ID without a display name.
  String? get shardLabel {
    final debug = state['debug'];
    if (debug is! Json) return null;
    for (final key in const ['shard_name', 'shard_id']) {
      final value = debug[key];
      if (value is! String) continue;
      final text = value.trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  // Missing an individual instrument isn't a scene transition. Use explicit
  // scene evidence from the host before replacing the pinned flight station.
  ({String reason, String station})? get unavailable {
    if (state['game'] == 1) return (reason: '主菜单', station: 'perf');
    if (state['game'] == 2) return (reason: '正在载入', station: 'perf');
    if (state['down'] == true) return (reason: '倒地', station: 'flight');
    if (state['turret'] == true || seated && state['role'] == 2) {
      return (reason: '炮塔', station: 'combat');
    }
    if (state['seated'] == false) {
      if (state['movement'] == null && view == 'perf') {
        return (reason: '暂无角色', station: 'perf');
      }
      return (
        reason: switch (state['movement']) {
          1 => '步行',
          2 => '舱外活动',
          _ => '离座',
        },
        station: 'flight',
      );
    }
    return null;
  }

  // On foot, 01 shows personal and mission readings instead of flight instruments.
  ({String reason, String station})? unavailableFor(String station) {
    final scene = unavailable;
    if (scene == null) return null;
    return switch (station) {
      'engineering' => scene,
      'flight' when scene.station != 'flight' => scene,
      'combat' when scene.station != 'combat' => scene,
      _ => null,
    };
  }

  // Route only a player's tap, using the host's first (highest-priority)
  // raw alert, not the enriched banner text or the auto-follow suggestion.
  String get alarmStation => switch (alarms.firstOrNull) {
    '导弹来袭，请采取对抗措施' || '舰体受击' || '接近警告' || '诱饵弹余量低' => 'combat',
    final String alert when alert.endsWith('盾过低') => 'combat',
    '武器系统未供电' => unavailable?.station == 'combat' ? 'combat' : 'engineering',
    '角色失去行动能力' ||
    '血氧过低' ||
    '生命值过低' ||
    '大气不可呼吸' ||
    '量子航行即将抵达' ||
    '近地下降过快' => 'flight',
    _ => view,
  };

  // Keep the actual ratio for drawing; only the displayed integer is floored.
  double? progress(String key) {
    final v = number(key);
    return v != null && v >= 0 && v <= 100 ? v : null;
  }

  String get alignmentNote =>
      switch ((progress('calibration'), progress('spool'))) {
        (null, null) => '未提供目标校准与引擎启动进度',
        (null, _) => '未提供目标校准进度',
        (_, null) => '未提供引擎启动进度',
        (100, 100) => '两项已就绪 · 等待游戏进入航行',
        (_, 100) => '引擎已就绪 · 目标校准中',
        (100, _) => '目标已对准 · 引擎启动中',
        _ => '校准与启动同步进行',
      };

  // Only enrich an existing alert. Never reproduce the host thresholds or
  // read the moving pointer's interpolated value to decide what to display.
  String get alarmText => alarms
      .map((alarm) {
        if (alarm != '近地下降过快') return alarm;
        final radar = number('radar'), vertical = number('vertical');
        final height = radar == null || radar < 0
            ? '—'
            : reading(radar, unit: ' m');
        final rate = reading(
          vertical,
          digits: 1,
          unit: ' m/s',
        ).replaceFirst('-', '−');
        return '下降过快 · $height / $rate　请减小下降率';
      })
      .join('　·　');
  bool get inQuantum =>
      mode == 'startup' || mode == 'align' || mode == 'travel';
  String get mode => !seated
      ? 'empty'
      : switch (state['phase']) {
          3 => 'align',
          4 => 'travel',
          _ when state['quantumActive'] == true => 'startup',
          _ => state['approach'] == true ? 'approach' : 'flight',
        };
  double? number(String key) {
    final v = state[key];
    return seated && v is num && v.isFinite ? v.toDouble() : null;
  }

  factory Frame.parse(Json packet) {
    final status = packet['status'];
    final data = packet['state'];
    if (status != 'connected' || data is! Json) {
      // Never display native error text, addresses or server-provided messages.
      return switch ((status, packet['linkDetail'])) {
        ('connecting', 'waiting_frame') => const Frame._link(
          '端口已连通 · 等待首帧',
          '主菜单可能暂不发送遥测。如果已在游戏中，请等待新数据，读数会自动恢复。',
        ),
        ('disconnected', 'refused') => const Frame._link(
          '端口拒绝连接 · 正在重连',
          '请开启 Game Telemetry，将 Local Services Access 设为 External，并核对游戏端口。',
        ),
        ('disconnected', 'timeout') => const Frame._link(
          '连接超时 · 正在重连',
          '请核对电脑 IPv4、游戏端口和同一私网内的设备互访，检查 Windows 专用网络防火墙。',
        ),
        ('disconnected', 'permission') => const Frame._link(
          '网络访问受限 · 正在重连',
          '请在系统设置中允许 VEGA 访问本地网络。',
        ),
        ('disconnected', 'unreachable') => const Frame._link(
          '无法连接游戏电脑 · 正在重连',
          '请确认两端在同一可信私网，使用游戏电脑的 IPv4 而非 127.0.0.1，并检查本地网络权限。',
        ),
        ('disconnected', 'unavailable') => const Frame._link(
          '遥测服务暂不可用 · 正在重连',
          '端口已连通。请核对游戏端口，确认 Game Telemetry 已开启且游戏已生成遥测口令。',
        ),
        ('disconnected', 'first_frame_timeout') => const Frame._link(
          '首帧超时 · 正在重连',
          '主菜单可能暂不发送遥测。如果已在游戏中，请检查 Game Telemetry 开关和端口。',
        ),
        _ => Frame(links[status] ?? '连接中断 · 等待重连'),
      };
    }
    final alarms = packet['alarms'];
    return Frame(
      '实时',
      data,
      alarms is List ? alarms.whereType<String>().toList() : const [],
      stations.containsKey(packet['view'])
          ? packet['view'] as String
          : 'flight',
    );
  }
}

typedef WindowActions = ({
  VoidCallback drag,
  VoidCallback minimize,
  VoidCallback close,
});

class ScreenModel extends ChangeNotifier {
  ScreenModel({this.reminders});
  final Reminders? reminders;
  Future<Json> Function(Json)? sendAction;
  List<Json> actions = const [];
  String deckState = 'readonly', receipt = '';
  int deckRevision = 0;
  int? _epoch;
  String? actionDescription, _ticket;
  bool pending = false;

  // Local to this screen, like the pinned station. Changing stations or ships
  // must not silently switch the pilot back to a different set of keys.
  bool _commonDeck = false;
  bool get commonDeck => _commonDeck;
  void switchDeck() {
    _commonDeck = !_commonDeck;
    notifyListeners();
  }

  void _updateDeck(Json? view) {
    final state = view?['state'] as String? ?? 'readonly';
    if (_epoch != view?['epoch'] || deckState != state) {
      deckRevision++;
      actions = const [];
      pending = false;
      actionDescription = null;
      receipt = '';
      _epoch = view?['epoch'] as int?;
      deckState = state;
    }
    _ticket = view?['ticket'] as String?;
    if (view?['actions'] case final List list) {
      actions = list.whereType<Json>().toList(growable: false);
    }
  }

  Json? command(String name, int hold) {
    if (station != 'flight' ||
        frame.unavailable != null ||
        pending ||
        deckState != 'ready' ||
        _ticket == null ||
        !frame.seated ||
        frame.state['pilot'] != true ||
        !actions.any(
          (a) =>
              a['action_name'] == name &&
              (hold == 0 || hold == 800 && a['holdable'] == true),
        )) {
      return null;
    }
    return {'ticket': _ticket, 'name': name, 'hold': hold};
  }

  Future<void> trigger(
    String name,
    int hold,
    int revision, {
    String? label,
  }) async {
    final send = sendAction, request = command(name, hold);
    if (revision != deckRevision || send == null || request == null) return;
    pending = true;
    _ticket = null;
    // Capture the gesture, not the current filter, page or a later telemetry value.
    actionDescription =
        '${label ?? name} · ${hold == 0 ? '单次' : '保持 ${hold / 1000} 秒'}';
    receipt = '处理中';
    notifyListeners();
    const unknown = '回执未知 · 请核对游戏，不会重试';
    String text;
    try {
      final reply = await send(request).timeout(const Duration(seconds: 4));
      text = switch (reply['status']) {
        1 => '请求已受理 · 以遥测为准',
        2 => '未知动作',
        3 => '当前场景不可用',
        4 => '已限频 · 请稍后手动操作',
        5 => '操作失败',
        6 => '不支持保持',
        7 => '游戏已阻止操作',
        _ => reply['error'] as String? ?? unknown,
      };
    } on LinkError catch (err) {
      text = err.reason;
    } catch (_) {
      text = unknown;
    }
    if (revision != deckRevision) return;
    pending = false;
    receipt = text;
    notifyListeners();
  }

  @override
  void dispose() {
    deckRevision++;
    sendAction = null;
    reminders?.dispose();
    super.dispose();
  }

  WindowActions? window;
  Future<bool> Function()? confirmTray;
  final live = LiveReadings();
  Frame frame = const Frame('未连接');
  String? pinned;
  String get station => pinned ?? frame.view;
  bool motion = true;
  bool ambient = true;
  // Count distinct displayed samples, not UI repaints or a game frame rate.
  int samples = 0;
  void setAmbient(bool enabled) {
    ambient = enabled;
    notifyListeners();
  }

  // Reopen at the top even when the user has scrolled down on this station.
  int alarmVisit = 0;
  String? _inspectedAlarm;
  String? takeInspectedAlarm() {
    final alarm = _inspectedAlarm;
    _inspectedAlarm = null;
    return alarm;
  }

  void inspectAlarm() {
    if (frame.alarms.isEmpty) return;
    alarmVisit++;
    select(frame.alarmStation, alarm: frame.alarms.first);
  }

  void select(String? id, {String? alarm}) {
    if (id != null && !stations.containsKey(id)) return;
    _inspectedAlarm = alarm;
    pinned = id;
    notifyListeners();
  }

  void setMotion(bool enabled) {
    motion = enabled;
    notifyListeners();
  }

  void receive(Json packet) {
    final next = Frame.parse(packet);
    if (next.state['time'] != null &&
        next.state['time'] != frame.state['time']) {
      samples++;
    }
    _updateDeck(next.state.isEmpty ? null : packet['deck'] as Json?);
    final prior = live.generation;
    final edges = live.accept(next.state, packet);
    if (prior != live.generation ||
        next.alarms.firstOrNull != _inspectedAlarm) {
      _inspectedAlarm = null;
    }
    if (frame.state.isNotEmpty &&
        next.state.isNotEmpty &&
        prior != live.generation) {
      reminders?.stop();
    }
    reminders?.update(next.state, next.alarms, edges);
    frame = next;
    notifyListeners();
  }

  void clear(String message) {
    _inspectedAlarm = null;
    _updateDeck(null);
    live.clear();
    reminders?.stop();
    frame = Frame(message);
    notifyListeners();
  }
}
