// Synthetic comparison harness. Not imported by the shipped entry point.
import 'package:cockpit/instruments.dart';
import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final model = ScreenModel();
  var scene = 0;
  void advance() {
    final phase = scene++ % 6;
    if (phase == 5) {
      model.clear('合成演示 · 已断开');
      return;
    }
    model.receive({
      'status': 'connected',
      'view': 'flight',
      'alarms': phase == 4 ? ['导弹来袭'] : [],
      'state': {
        'ship': '合成演示 · 游隼 07',
        'mode': 'SCM',
        'seated': true,
        'key': 'Test',
        'time': 1000,
        'speed': phase == 1 ? 26 : 286,
        'radar': phase == 1 ? 35 : 1240,
        'heading': 247,
        'altitude': 1600,
        'density': .82,
        'vertical': phase == 1 ? -2.6 : 9.8,
        'g': 1.3,
        'approach': phase == 1,
        'gear': phase == 1 ? 3 : 1,
        'hydrogen': 76,
        'boost': 94,
        'quantum': 82,
        'power': {for (final key in circuits.keys) key: true},
        'shield': 85,
        'hull': 98,
        'decoy': 24,
        'noise': 3,
        'preset': '01',
        'faces': [
          for (final (name, n) in [('前', 96), ('后', 68), ('左', 92), ('右', 84)])
            {'name': name, 'value': n},
        ],
        'phase': phase == 2
            ? 3
            : phase == 3
            ? 4
            : 1,
        'spool': 62,
        'calibration': 86,
        'eta': 145,
        'destination': '微科星',
        'remaining': 4123098,
        'path': ['斯坦顿', '微科星'],
        'contract': {
          'title': '向新巴贝奇运送物资',
          'current_objective': {'text': '前往星际航空港货运区'},
          'objectives_total': 4,
          'objectives_completed': 2,
          'ends_at_unix_ms': 2537000,
        },
        'health': 97,
        'oxygen': 98,
        'food': 76,
        'water': 84,
        'heart': 84,
        'temperature': 36.8,
        'radiation': .016,
        'switches': {
          for (final k in switches.keys)
            k: k == 'gear'
                ? phase == 1
                : ['coupled', 'gsafe', 'lock'].contains(k),
        },
        'debug': {
          'fps': 68,
          'network': {'ping_ms': 24},
        },
      },
    });
  }

  advance();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: night,
        textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Vega'),
      ),
      home: Panel(model: model, remote: true, onSettings: advance),
    ),
  );
}
