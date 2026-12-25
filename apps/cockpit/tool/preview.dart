// Test-only, deterministic counterpart of the KKPA-585 R5 lab. The production
// binary has no scene selector, simulated frames or game actions.
import 'dart:async';
import 'dart:math' as math;

import 'package:cockpit/model.dart';
import 'package:cockpit/panel.dart';
import 'package:cockpit/skyline.dart';
import 'package:cockpit/status_strip.dart';
import 'package:cockpit/wings.dart';
import 'package:cockpit/settings.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: cockpitTheme(),
    home: const Demo(),
  ),
);

class Demo extends StatefulWidget {
  const Demo({super.key});
  @override
  State<Demo> createState() => _DemoState();
}

class _DemoState extends State<Demo> {
  final model = ScreenModel()..samples = 4207;
  Timer? timer;
  int scene = 0, tick = 0;
  bool closed = false, remote = false;
  static const names = ['飞行', '进近', '对准', '跃迁', '冷却', '导弹', '缺值', '断流'];
  @override
  void initState() {
    super.initState();
    model.sendAction = (_) async {
      scheduleMicrotask(sample);
      return {'error': '合成演示 · 未连接游戏'};
    };
    sample();
  }

  @override
  void dispose() {
    timer?.cancel();
    model.dispose();
    super.dispose();
  }

  void sample() {
    if (scene == 7) {
      model.clear('合成演示 · 遥测已过期');
      return;
    }
    final landing = scene == 1,
        quantum = scene == 2 || scene == 3,
        missing = scene == 6;
    final wave = math.sin(tick * .04);
    final now = DateTime(2026, 1, 1, 14, 26, 8).millisecondsSinceEpoch;
    model.receive({
      'status': 'connected',
      'deck': {
        'state': missing ? 'readonly' : 'ready',
        'epoch': scene,
        'ticket': 'preview',
        'actions': [
          for (final name in [
            'v_toggle_landing_system',
            'v_lights',
            'v_invoke_ping',
            'v_toggle_all_doors',
            'v_ifcs_vector_decoupling_toggle',
            'v_ifcs_speed_limiter_toggle',
            'v_ifcs_toggle_gforce_safety',
            'v_light_amplification_toggle',
            'v_power_toggle_thrusters',
            'v_power_toggle_weapons',
          ])
            {
              'action_name': name,
              'holdable': name == 'v_invoke_ping',
              'category': 'spaceship_general',
            },
        ],
      },
      'view': scene == 5 ? 'combat' : 'flight',
      if (scene == 5 && tick == 0)
        'notices': [
          for (final text in ['导弹来袭，请采取对抗措施', '后盾过低'])
            {'time': now, 'text': text, 'alarm': true},
        ],
      'alarms': landing
          ? ['近地下降过快']
          : scene == 5
          ? ['导弹来袭，请采取对抗措施', '后盾过低']
          : [],
      'state': {
        'ship': '游隼 07',
        'game': 3,
        'movement': 3,
        'shieldPaused': quantum,
        'indicators': {
          for (final k in [
            'pwr',
            'wpn',
            'thr',
            'shld',
            'cool',
            'qdrv',
            'radr',
            'hit',
            'prox',
          ])
            k: 1,
          'misl': scene == 5 ? 5 : 1,
        },
        'feedback': {
          for (final group in ['angular', 'linear'])
            group: {
              for (final axis in ['x', 'y', 'z'])
                axis: {'resistance': .18, 'damping': .42},
            },
          'gunfire': 0,
          'stick_shaker': 0,
        },
        'mode': quantum ? 'NAV' : 'SCM',
        'seated': true,
        'pilot': true,
        'key': 'Test',
        'time': now + tick * 50,
        'speed': landing ? 32 : 286 + 68 * wave,
        'radar': missing
            ? null
            : landing
            ? 24
            : 1240 + 38 * wave,
        'heading': 247 + 19 * wave,
        'altitude': landing ? 384 : 1600,
        'density': quantum ? null : .82,
        'vertical': landing ? -6.2 : 9.8,
        'g': 1.3,
        'approach': landing,
        'sinkWarning': landing,
        'landed': false,
        'gear': landing ? 3 : 1,
        'hydrogen': 76,
        'boost': 94,
        'quantum': 82,
        'power': {for (final key in circuits.keys) key: true},
        'shield': scene == 5 ? 72 : 85,
        'hull': 98,
        'decoy': 24,
        'noise': 3,
        'preset': '01',
        'missile': scene == 5,
        'hit': false,
        'prox': false,
        'weapons': [
          for (int i = 0; i < 3; i++)
            {
              'name': ['脉冲炮 · 左舷', '脉冲炮 · 右舷', '机腹动能炮'][i],
              'is_powered': true,
              'contained_in_preset': i < 2,
              'ready_to_fire': i < 2,
            },
        ],
        'faces': [
          for (final (name, n) in [
            ('前', 96),
            ('后', scene == 5 ? 16 : 68),
            ('左', 92),
            ('右', 84),
          ])
            {'name': name, 'value': n, 'low': n < 20},
        ],
        'phase': scene == 2
            ? 3
            : scene == 3
            ? 4
            : scene == 4
            ? 5
            : 1,
        'spool': math.min(100, 36 + tick * .6),
        'calibration': math.min(100, 14 + tick * .5),
        'eta': math.max(0, 108 - tick * .05),
        if (quantum) 'destination': '弧光星',
        'remaining': 7142000000,
        'path': ['斯坦顿', '微科星'],
        'jurisdiction': '微科集团',
        'safe': false,
        'contract': {
          'giver_name': '新巴贝奇物流中心',
          'title': '向新巴贝奇运送物资',
          'current_objective': {'text': '前往星际航空港货运区'},
          'objectives_total': 4,
          'objectives_completed': 2,
          'ends_at_unix_ms': now + 2536000,
        },
        'health': 97,
        'oxygen': 99,
        'food': 76,
        'water': 84,
        'heart': 84 + (wave * 6).round(),
        'external': -22.6,
        'pressure': .89,
        'gravity': 1,
        'breathable': true,
        'intoxication': 0,
        'temperature': 36.8,
        'radiation': .016,
        'crime': 0,
        'uec': '48650',
        'switches': {
          for (final k in switches.keys)
            k: k == 'gear' ? landing : ['coupled', 'gsafe', 'lock'].contains(k),
        },
        if (!missing)
          'debug': {
            'shard_name': 'DEMO-AP-042',
            'fps': 68 + tick ~/ 20 % 5,
            'frame_time_ms': 14.7,
            'main_thread_ms': 8.3,
            'render_thread_ms': 5.1,
            'gpu_ms': 12.2,
            'vram': {'used_mb': 8192, 'budget_mb': 12288},
            'server': {
              'fps': 26,
              'min_frame_time_ms': 21,
              'max_frame_time_ms': 62,
              'hitch_count': 0,
            },
            'network': {
              'ping_ms': 24,
              'packet_loss_percent': 0,
              'bits_per_second_in': 172200,
              'bits_per_second_out': 64000,
            },
          },
      },
    });
  }

  void play() {
    setState(() {
      if (timer == null) {
        timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
          tick++;
          sample();
        });
      } else {
        timer?.cancel();
        timer = null;
      }
    });
  }

  void change(int index) {
    setState(() {
      scene = index;
      tick = 0;
      sample();
    });
  }

  void hide() => setState(() => closed = true);
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    if (closed) {
      return Scaffold(
        body: Center(
          child: FilledButton(
            onPressed: () => setState(() => closed = false),
            child: const Text('合成演示 · 恢复座舱'),
          ),
        ),
      );
    }
    final bar = ColoredBox(
      color: const Color(0xff101c27),
      child: SizedBox(
        height: w <= 680 ? 38 : 40,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: w < 680
                ? 6
                : w < 1020
                ? 20
                : w * .03,
          ),
          child: Row(
            spacing: w < 680 ? 1 : 8,
            children: [
              Text(w <= 680 ? '合成' : '合成演示', style: type(13, warn)),
              TextButton(
                onPressed: play,
                child: Text(
                  timer == null ? '▶ 播放' : 'Ⅱ 暂停',
                  style: type(13, pale),
                ),
              ),
              if (w < 1020) const Spacer(),
              for (var i = 0; i < (w < 370 ? 3 : 5); i++)
                SizedBox(
                  width: w < 680 ? 37 : 46,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(32, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: i == scene
                          ? const Color(0xff264966)
                          : null,
                    ),
                    onPressed: () => change(i),
                    child: Text(
                      names[i],
                      style: type(13, i == scene ? pale : dim),
                    ),
                  ),
                ),
              const Spacer(),
              if (w >= 1020) ...[
                TextButton(
                  onPressed: () => setState(() => remote = !remote),
                  child: Text(remote ? '远端视角' : '本机视角', style: type(13, dim)),
                ),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    barrierColor: const Color(0xcc030810),
                    builder: (ctx) => Center(
                      child: ReviewDevice(
                        capable: true,
                        label: '平板 A',
                        proof: '482105',
                        reject: () => Navigator.pop(ctx),
                        approve: () => Navigator.pop(ctx),
                        remember: true,
                      ),
                    ),
                  ),
                  child: Text('核对新设备', style: type(13, dim)),
                ),
              ],
              PopupMenuButton<int>(
                tooltip: '更多场景',
                onSelected: change,
                itemBuilder: (_) => [
                  for (final (i, name) in names.indexed)
                    PopupMenuItem(value: i, child: Text(name)),
                ],
                child: Text('更多', style: type(13, dim)),
              ),
            ],
          ),
        ),
      ),
    );
    return Panel(
      model: model,
      remote: remote,
      banner: bar,
      window: remote || w <= 680
          ? null
          : (drag: () {}, minimize: hide, close: hide),
      onSettings: () => setState(() => model.setMotion(!model.motion)),
    );
  }
}
