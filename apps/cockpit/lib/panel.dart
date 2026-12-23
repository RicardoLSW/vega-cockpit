import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'instruments.dart';
import 'model.dart';

const icons = {
  'flight': 'flight',
  'combat': 'combat',
  'engineering': 'power',
  'quantum': 'quantum',
  'mission': 'navigate',
  'life': 'helmet',
  'perf': 'cpu',
};
const circuits = {
  'powerplants': '发电机',
  'engines': '引擎',
  'weapons': '武器',
  'coolers': '冷却器',
  'life_support': '生命维持',
  'gravity_generators': '重力',
  'sensors': '传感器',
  'shield_generators': '盾发生器',
  'shield_emitters': '盾发射器',
};
const switches = {
  'gear': ('起落架', '放下', '收起'),
  'doors': ('舱门', '打开', '关闭'),
  'lock': ('门锁', '已锁', '解锁'),
  'lights': ('外部灯光', '开启', '关闭'),
  'cruise': ('巡航', '开启', '关闭'),
  'coupled': ('耦合', '开启', '关闭'),
  'night': ('夜视', '开启', '关闭'),
  'gsafe': ('过载保护', '开启', '关闭'),
};

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.model,
    required this.remote,
    required this.onSettings,
  });
  final ScreenModel model;
  final bool remote;
  final VoidCallback onSettings;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        const Sky(),
        SafeArea(
          child: CallbackShortcuts(
            bindings: {
              for (int i = 0; i < 9; i++)
                SingleActivator(
                  LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
                ): () =>
                    model.select(stations.keys.elementAt(i)),
              const SingleActivator(LogicalKeyboardKey.digit0): () =>
                  model.select(null),
            },
            child: Focus(
              autofocus: true,
              child: ListenableBuilder(
                listenable: model,
                builder: (context, _) {
                  final f = model.frame;
                  final wide = MediaQuery.sizeOf(context).width >= 1000;
                  final id = model.station;
                  final motion =
                      model.motion && !MediaQuery.disableAnimationsOf(context);
                  final title =
                      '0${stations.keys.toList().indexOf(id) + 1} / ${id == 'flight' ? '综合驾驶舱' : stations[id]}';
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: wide ? 32 : 10,
                      vertical: 6,
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            if (wide) ...[
                              const Icon(
                                Icons.keyboard_double_arrow_down_rounded,
                                size: 38,
                                color: ice,
                              ),
                              Text(
                                'VEGA     ',
                                style: type(20).copyWith(
                                  letterSpacing: 3,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(title, style: type(17)),
                                  Text(
                                    [
                                      f.message,
                                      if (f.seated && f.state['ship'] != null)
                                        f.state['ship'],
                                      if (f.state['mode'] != null)
                                        f.state['mode'],
                                    ].join('   ·   '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: type(12, dim),
                                  ),
                                ],
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => model.select(
                                model.pinned == null ? id : null,
                              ),
                              icon: Icon(
                                model.pinned == null
                                    ? Icons.explore_outlined
                                    : Icons.push_pin,
                              ),
                              label: Text(model.pinned == null ? '跟随' : '已固定'),
                            ),
                            IconButton(
                              tooltip: '连接设置',
                              onPressed: onSettings,
                              icon: const Icon(Icons.tune),
                            ),
                          ],
                        ),
                        if (f.alarms.isNotEmpty)
                          Semantics(
                            liveRegion: true,
                            child: Row(
                              children: [
                                const Icon(Icons.warning_amber, color: danger),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    f.alarms.join('   ·   '),
                                    style: type(15, danger),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Expanded(
                          child: SingleChildScrollView(
                            key: ValueKey(id),
                            child: TweenAnimationBuilder<double>(
                              duration: Duration(
                                milliseconds: motion && f.alarms.isEmpty
                                    ? 245
                                    : 0,
                              ),
                              curve: timing,
                              tween: Tween(begin: 0, end: 1),
                              builder: (_, v, child) => Transform.translate(
                                offset: Offset(0, (1 - v) * 10),
                                child: child,
                              ),
                              child: _Station(model, remote, motion),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        _Navigation(model),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Navigation extends StatelessWidget {
  const _Navigation(this.model);
  final ScreenModel model;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final rows = c.maxWidth < 600 ? 2 : 1;
      final width = c.maxWidth / (rows == 2 ? 5 : 9);
      return Wrap(
        alignment: WrapAlignment.center,
        children: [
          for (final id in stations.keys)
            SizedBox(
              width: width - .1,
              height: rows == 2 ? 48 : 56,
              child: Semantics(
                selected: id == model.station,
                child: TextButton(
                  onPressed: () => model.select(id),
                  style: TextButton.styleFrom(
                    backgroundColor: id == model.station
                        ? const Color(0xff183b5c)
                        : null,
                    foregroundColor: id == model.station ? ice : dim,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  child: FittedBox(
                    child: Row(
                      children: [
                        if (width > 94) ...[
                          if (icons[id] != null)
                            glyph(icons[id]!, 20, dim)
                          else
                            Icon(
                              id == 'deck'
                                  ? Icons.grid_view
                                  : Icons.inventory_2_outlined,
                              size: 20,
                            ),
                          const SizedBox(width: 8),
                        ],
                        if (width > 78)
                          Text(
                            '0${stations.keys.toList().indexOf(id) + 1}  ',
                            style: type(11, dim),
                          ),
                        Text(stations[id]!),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _Station extends StatelessWidget {
  const _Station(this.model, this.remote, this.motion);
  final ScreenModel model;
  final bool remote, motion;
  Frame get f => model.frame;
  Json get s => f.state;
  Widget title(String text, String id) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: () => model.select(id),
      icon: glyph(icons[id]!),
      label: Text('$text  ›', style: type(17)),
    ),
  );
  Widget line(String key, String value, {Color color = ink}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(key, style: type(13, dim))),
        Flexible(child: fitted(value, 15, color)),
      ],
    ),
  );
  Widget bar(String icon, String key, String label) {
    final value = s[key];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Column(
        children: [
          Row(
            children: [
              glyph(icon, 17),
              const SizedBox(width: 6),
              Expanded(child: fitted(label, 14, dim)),
              const SizedBox(width: 4),
              Flexible(child: fitted(reading(value, unit: '%'), 18)),
            ],
          ),
          const SizedBox(height: 7),
          if (value is num)
            LinearProgressIndicator(
              value: (value / 100).clamp(0, 1),
              color: blue,
              backgroundColor: const Color(0xff304860),
              minHeight: 5,
              borderRadius: BorderRadius.circular(4),
            )
          else
            const SizedBox(height: 5),
        ],
      ),
    );
  }

  Widget get engineering => Column(
    children: [
      title('推进储备', 'engineering'),
      bar('hydrogen', 'hydrogen', '氢燃料'),
      bar('drive', 'quantum', '量子燃料'),
      bar('engines', 'boost', '加力余量'),
      const SizedBox(height: 18),
      title('供电回路', 'engineering'),
      LayoutBuilder(
        builder: (_, c) => Wrap(
          runSpacing: 17,
          children: [
            for (final e in circuits.entries)
              SizedBox(
                width: c.maxWidth / 3 - .2,
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        glyph(
                          switch (e.key) {
                            'coolers' => 'temperature',
                            'life_support' => 'health',
                            'sensors' => 'ping',
                            'shield_generators' ||
                            'shield_emitters' => 'combat',
                            _ => e.key,
                          },
                          22,
                          dim,
                        ),
                        const SizedBox(width: 4),
                        switch (s['power']?[e.key]) {
                          true => const Icon(
                            Icons.check,
                            size: 16,
                            color: good,
                          ),
                          false => const Icon(
                            Icons.power_off,
                            size: 16,
                            color: danger,
                          ),
                          _ => const Text('—'),
                        },
                      ],
                    ),
                    const SizedBox(height: 6),
                    fitted(e.value, 13, dim),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Text('✓ 已供电  ·  — 未知', style: type(12, dim)),
    ],
  );
  Widget get life => Column(
    children: [
      title('个人状态', 'life'),
      for (final pair in [
        [('health', 'health', '生命'), ('oxygen', 'oxygen', '血氧')],
        [('food', 'food', '饱食度'), ('water', 'water', '水分')],
      ])
        Row(
          children: [
            for (final (icon, key, label) in pair)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: bar(icon, key, label),
                ),
              ),
          ],
        ),
      line('心率', reading(s['heart'], unit: ' BPM')),
      line('体温', reading(s['temperature'], digits: 1, unit: ' °C')),
      line('环境辐射率 · 原值', reading(s['radiation'], digits: 3)),
      line('犯罪等级', remote ? '未共享' : reading(s['crime'])),
      line(
        '余额',
        remote
            ? '未共享'
            : s['uec'] == null
            ? '—'
            : '${s['uec']} UEC',
      ),
    ],
  );
  Widget get mission {
    final task = s['contract'];
    final end = task?['ends_at_unix_ms'], time = s['time'];
    final total = task?['objectives_total'],
        done = task?['objectives_completed'];
    final path = (s['path'] as List?)?.join('  /  ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title('追踪任务', 'mission'),
        if (path != null && path.isNotEmpty)
          Text(
            path,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: type(13, dim),
          ),
        Text(
          task?['title'] ?? '未收到追踪任务',
          style: type(19),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (task != null) ...[
          line(
            '目标',
            total is num && total > 0 && done is num ? '$done / $total' : '—',
          ),
          Text(
            task['current_objective']?['text'] ?? '—',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (total is num && total > 0 && done is num && done <= total)
            LinearProgressIndicator(value: done / total),
          line(
            '距截止 · 推算',
            end is num && time is num ? clock((end - time) / 1000) : '—',
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }

  Widget get indicators => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: const Color(0xff0e2131),
      borderRadius: BorderRadius.circular(20),
    ),
    child: LayoutBuilder(
      builder: (_, c) => Wrap(
        runSpacing: 12,
        children: [
          for (final e in switches.entries)
            SizedBox(
              width:
                  c.maxWidth /
                      (c.maxWidth > 800
                          ? 8
                          : c.maxWidth > 360
                          ? 4
                          : 3) -
                  .1,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  glyph(e.key, 18, dim),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Column(
                      children: [
                        fitted(e.value.$1, 12, dim),
                        fitted(switch (s['switches']?[e.key]) {
                          true => e.value.$2,
                          false => e.value.$3,
                          _ => '—',
                        }, 14),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
  Widget get combat => Column(
    children: [
      title('战斗与防御', 'combat'),
      line('舰体', reading(f.number('hull'), unit: '%')),
      line('总盾', reading(f.number('shield'), unit: '%')),
      for (final face in s['faces'] ?? [])
        line(
          '${face['name']}盾',
          reading(face['value'], unit: '%'),
          color: face['low'] == true ? danger : ink,
        ),
      line('武器预设', s['preset'] ?? '—'),
      line('诱饵弹 / 噪声场', '${reading(s['decoy'])} / ${reading(s['noise'])}'),
      for (final (key, label) in [
        ('missile', '导弹'),
        ('hit', '受击'),
        ('prox', '接近'),
      ])
        line(label, switch (s[key]) {
          true => '告警',
          false => '未报告威胁',
          _ => '—',
        }),
    ],
  );
  Widget get performance => Column(
    children: [
      title('性能监控', 'perf'),
      line('客户端', reading(s['debug']?['fps'], unit: ' FPS')),
      line('服务器', reading(s['debug']?['server']?['fps'], unit: ' FPS')),
      line('延迟', reading(s['debug']?['network']?['ping_ms'], unit: ' ms')),
      if (s['debug'] == null)
        const Text('未收到调试字段 · 请在游戏检查 Telemetry Debug Info'),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final instrument = FlightInstrument(f, motion: motion, remote: remote);
    if (model.station != 'flight') {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 620),
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              switch (model.station) {
                'combat' => combat,
                'engineering' => engineering,
                'mission' => mission,
                'life' => life,
                'perf' => performance,
                'quantum' =>
                  f.mode == 'align' || f.mode == 'travel'
                      ? instrument
                      : Column(
                          children: [
                            line('量子阶段', switch (s['phase']) {
                              1 => '关闭',
                              2 => '待机',
                              5 => '冷却',
                              _ => '—',
                            }),
                            line('目标校准', reading(s['calibration'], unit: '%')),
                            line('引擎启动', reading(s['spool'], unit: '%')),
                          ],
                        ),
                'deck' => Column(
                  children: [
                    indicators,
                    const Text('当前版本仅显示游戏反馈，尚未接入动作通道。请使用原版 Windows 操控台。'),
                  ],
                ),
                _ => const Text('此版本未接入历史记录。请在原版 Windows 黑匣子查看，设备配对不授予历史权限。'),
              },
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 970;
        final breathingRoom = wide
            ? (MediaQuery.sizeOf(context).height - 740).clamp(0.0, 160.0)
            : 0.0;
        final right = Column(
          children: [if (wide) mission, life, if (!wide) mission],
        );
        return Column(
          children: [
            SizedBox(height: breathingRoom * .2),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 22, child: engineering),
                  const SizedBox(width: 18),
                  Expanded(flex: 58, child: instrument),
                  const SizedBox(width: 18),
                  Expanded(flex: 22, child: right),
                ],
              )
            else ...[
              instrument,
              const SizedBox(height: 12),
              if (c.maxWidth > 570)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: right),
                    const SizedBox(width: 28),
                    Expanded(child: engineering),
                  ],
                )
              else ...[
                right,
                engineering,
              ],
            ],
            Padding(
              padding: EdgeInsets.symmetric(vertical: 14 + breathingRoom * .20),
              child: Wrap(
                spacing: 24,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  Text('武器预设   ${s['preset'] ?? '—'}'),
                  Text(
                    '大气密度   ${reading(f.number('density'), digits: 2, unit: ' kg/m³')}',
                  ),
                  Text('客户端   ${reading(s['debug']?['fps'], unit: ' FPS')}'),
                  Text(
                    '网络   ${reading(s['debug']?['network']?['ping_ms'], unit: ' ms')}',
                  ),
                ],
              ),
            ),
            indicators,
          ],
        );
      },
    );
  }
}
