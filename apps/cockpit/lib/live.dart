import 'dart:collection';

typedef Json = Map<String, dynamic>;
typedef Sample = ({int time, double? bpm});
typedef Notice = ({int time, String text, bool alarm});

double? finite(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

/// Screen-local samples start at connection, not from a private host archive.
/// Updated when a snapshot arrives, including when another station is visible.
class LiveReadings {
  final timeline = ListQueue<Notice>();
  final pulse = ListQueue<Sample>();
  int generation = 0;
  int? _last, _referenceTime;
  Object? _identity;
  bool _gap = false;
  final _previous = <String, double>{};
  final _reference = <String, double>{};
  final delta = <String, double>{};

  void clear() {
    generation++;
    timeline.clear();
    pulse.clear();
    _last = _referenceTime = null;
    _identity = null;
    _gap = false;
    _reference.clear();
    _previous.clear();
    delta.clear();
  }

  List<Notice> accept(Json state, Json packet) {
    final time = state['time'];
    if (time is! int || time.abs() > 8640000000000000) {
      clear();
      return const [];
    }
    final identity = (
      state['scene'],
      state['key'],
      state['ship'],
      state['seat'],
      state['role'],
      state['seated'],
      state['game'],
    );
    if (_identity != identity ||
        _last != null && (time < _last! || time - _last! > 2000)) {
      clear();
    }
    _identity = identity;
    final previousTime = _last;
    _last = time;
    final fresh = <Notice>[];
    if (packet['noticeGap'] == true) {
      fresh.add((time: time, text: '本屏读取落后 · 事件可能不完整', alarm: false));
    }
    for (final edge
        in (packet['notices'] as List? ?? const []).whereType<Json>()) {
      final at = edge['time'], text = edge['text'];
      if (at is int &&
          at.abs() <= 8640000000000000 &&
          text is String &&
          at <= time &&
          (previousTime == null || at > previousTime)) {
        fresh.add((time: at, text: text, alarm: edge['alarm'] == true));
      }
    }
    for (final edge in fresh) {
      timeline.addFirst(edge);
      if (timeline.length > 24) timeline.removeLast();
    }
    final bpm = finite(state['heart']);
    _gap |= bpm == null;
    if (pulse.isEmpty || time - pulse.last.time >= 1000) {
      pulse.add((time: time, bpm: _gap ? null : bpm));
      _gap = false;
      if (pulse.length > 60) pulse.removeFirst();
    }
    final debug = state['debug'];
    final tick = _referenceTime == null || time - _referenceTime! >= 1000;
    if (tick) {
      _referenceTime = time;
      _previous
        ..clear()
        ..addAll(_reference);
    }
    delta.clear();
    for (final (key, value) in [
      ('fps', debug?['fps']),
      ('server', debug?['server']?['fps']),
      ('ping', debug?['network']?['ping_ms']),
    ]) {
      final n = finite(value);
      if (n == null) {
        _previous.remove(key);
        _reference.remove(key);
        continue;
      }
      if (tick) _reference[key] = n;
      if (_previous[key] case final before?) delta[key] = n - before;
    }
    // The private pipe can batch events after a UI stall. Keep recent history
    // for inspection but never replay old speech when the renderer catches up.
    return fresh
        .where((edge) => time - edge.time <= 1500)
        .toList(growable: false);
  }
}
