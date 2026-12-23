import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;

abstract interface class LocalHost {
  Future<dynamic> request(String op, [Json args = const {}]);
  Future<void> quit();
  void summary(String text);
  void Function()? stopped;
}

class LinkError implements Exception {
  const LinkError(this.reason);
  final String reason;
}

const stations = {
  'flight': '驾驶舱',
  'combat': '战斗',
  'engineering': '工程',
  'quantum': '量子',
  'mission': '任务',
  'life': '生命',
  'deck': '操控台',
  'perf': '性能',
  'archive': '黑匣子',
};
const links = {
  'connecting': '正在连接本机',
  'connected': '实时',
  'stale': '遥测断流 · 等待重连',
  'limited': '连接限频 · 等待重连',
  'disconnected': '连接中断 · 正在重连',
  'reconnecting': '正在重连',
  'unauthenticated': '口令失效 · 请在电脑重新连接',
  'incompatible': '协议不兼容 · 请核对 SDK 版本',
};

double shortArc(double from, double to) => (to - from + 180) % 360 - 180;
String reading(Object? value, {int digits = 0, String unit = ''}) =>
    value is num && value.isFinite
    ? '${value.toStringAsFixed(digits)}$unit'
    : '—';
String clock(num? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0) return '—';
  final s = seconds.ceil();
  return [
    s ~/ 3600,
    s ~/ 60 % 60,
    s % 60,
  ].map((v) => '$v'.padLeft(2, '0')).join(':');
}

/// Complete Rust snapshots, never incremental patches. No derived warnings here.
class Frame {
  const Frame(
    this.message, [
    this.state = const {},
    this.alarms = const [],
    this.view = 'flight',
  ]);
  final String message, view;
  final Json state;
  final List<String> alarms;
  bool get seated => state['seated'] == true;
  String get mode => !seated
      ? 'empty'
      : switch (state['phase']) {
          3 => 'align',
          4 => 'travel',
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
      return Frame(links[status] ?? '连接中断 · 等待重连');
    }
    final alarms = packet['alarms'];
    return Frame(
      '实时',
      packet['trip'] == null ? data : {...data, 'trip': packet['trip']},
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
  WindowActions? window;
  Frame frame = const Frame('未连接');
  String? pinned;
  // R5 follows quantum *inside* station 01. Only the player's selection opens
  // detail 04. Higher-priority combat/survival recommendations still win.
  String get station =>
      pinned ??
      (frame.view == 'quantum' &&
              (frame.mode == 'align' || frame.mode == 'travel')
          ? 'flight'
          : frame.view);
  bool motion = true;
  bool ambient = true;
  // Count distinct displayed samples, not UI repaints or a game frame rate.
  int samples = 0;
  List<String> slots = const [
    'gear',
    'doors',
    'lock',
    'lights',
    'cruise',
    'coupled',
    'night',
    'gsafe',
  ];
  void setSlots(List<String> selected) {
    if (selected.isEmpty || selected.length > 8) return;
    slots = List.unmodifiable(selected);
    notifyListeners();
  }

  void setAmbient(bool enabled) {
    ambient = enabled;
    notifyListeners();
  }

  void select(String? id) {
    if (id != null && !stations.containsKey(id)) return;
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
    frame = next;
    notifyListeners();
  }

  void clear(String message) {
    frame = Frame(message);
    notifyListeners();
  }
}
