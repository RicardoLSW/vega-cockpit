import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'live.dart';

/// Optional foreground outputs only. No reference to deck, transport or game.
class Reminders extends ChangeNotifier {
  Reminders(this.output);
  final Future<bool> Function(String method, Object? value) output;
  bool voice = false, vibration = false;
  String voiceHint = '', vibrationHint = '';
  String? _spoken;
  double? _lastLevel;
  int _speechId = 0, _buzzId = 0;

  Future<bool> _send(String method, Object? value) async {
    try {
      return await output(method, value).timeout(const Duration(seconds: 4));
    } catch (_) {
      return false;
    }
  }

  void setVoice(bool enabled) {
    voice = enabled;
    voiceHint = '';
    _spoken = null;
    unawaited(_say(enabled ? '中文告警已开启' : null));
    notifyListeners();
  }

  void setVibration(bool enabled) {
    vibration = enabled;
    vibrationHint = '';
    unawaited(_buzz(enabled ? 60 : 0));
    notifyListeners();
  }

  Future<void> _say(String? text) async {
    final id = ++_speechId;
    final ok = await _send('speak', text);
    if (!ok && text != null && id == _speechId) {
      // A timed-out native initializer can still finish. Explicitly cancel it.
      unawaited(_send('speak', null));
      voice = false;
      _spoken = null;
      voiceHint = '本机中文语音不可用 · 请检查离线语音包，保留文字告警';
      notifyListeners();
    }
  }

  Future<void> _buzz(int ms) async {
    final id = ++_buzzId;
    if (!await _send('vibrate', ms) && ms > 0 && id == _buzzId) {
      vibration = false;
      vibrationHint = '设备不支持振动或未允许使用';
      notifyListeners();
    }
  }

  void update(Json state, List<String> alarms, List<Notice> fresh) {
    if (state.isEmpty) {
      stop();
      return;
    }
    if (voice) {
      // Only the highest active alarm, and only on a host-confirmed edge.
      // A lower-priority arrival cannot interrupt a missile warning.
      final first = alarms.firstOrNull;
      if (first != null &&
          _spoken != first &&
          fresh.any((e) => e.alarm && e.text == first)) {
        _spoken = first;
        unawaited(_say(first));
      } else if (_spoken != null && _spoken != first) {
        _spoken = null;
        unawaited(_say(null));
      }
    }
    final f = state['feedback'];
    final level = math.max(
      finite(f?['gunfire']) ?? 0.0,
      finite(f?['stick_shaker']) ?? 0.0,
    );
    if (vibration && level > .15 && _lastLevel != null && _lastLevel! <= .15) {
      unawaited(_buzz((level.clamp(0, 1) * 160).round()));
    }
    _lastLevel = f == null ? null : level;
  }

  void stop() {
    _lastLevel = null;
    _spoken = null;
    if (voice) unawaited(_say(null));
    if (vibration) unawaited(_buzz(0));
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
