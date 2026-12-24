import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'circuit_map.dart';
import 'instruments.dart';
import 'model.dart';
import 'pulse.dart';
import 'skyline.dart';
import 'wings.dart';

String _name(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : '—';
String _flag(Object? value, String yes, String no) => switch (value) {
  true => yes,
  false => no,
  _ => '—',
};
String _power(Object? value) => _flag(value, '已供电', '未供电');
String _stamp(Object? value, {bool date = false}) {
  if (value is! int || value.abs() > 8640000000000000) return '—';
  final at = DateTime.fromMillisecondsSinceEpoch(value);
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${date ? '${at.year}-${pad(at.month)}-${pad(at.day)} ' : ''}${pad(at.hour)}:${pad(at.minute)}:${pad(at.second)}';
}

/// The outer panel owns scrolling, alarms, safe areas and station navigation.
/// Columns collapse in reading order. No secondary subscriptions per station.
class LiveStation extends StatefulWidget {
  const LiveStation(
    this.wings,
    this.core,
    this.height,
    this.motion, {
    super.key,
  });
  final Wings wings;
  final Widget core;
  final double height;
  final bool motion;
  @override
  State<LiveStation> createState() => _LiveStationState();
}

class _LiveStationState extends State<LiveStation> {
  Wings get w => widget.wings;
  ScreenModel get model => w.model;
  Json get s => w.s;
  late int selected = model.frame.alarms.firstOrNull == '武器系统未供电'
      ? circuits.keys.toList().indexOf('weapons')
      : 0;
  bool showIndicators = false;
  final loadoutAnchor = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Panel keys an explicit alarm visit separately, even from the same page.
    // Scroll once after layout; incoming telemetry must not move the viewport.
    if (model.takeInspectedAlarm() == '武器系统未供电' && model.station == 'combat') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final anchor = loadoutAnchor.currentContext;
        if (anchor != null) Scrollable.ensureVisible(anchor);
      });
    }
  }

  Widget jump(String label, String station) => FilledButton.tonal(
    onPressed: () => model.select(station),
    style: FilledButton.styleFrom(
      backgroundColor: const Color(0xff21383e),
      foregroundColor: ink,
      minimumSize: const Size(0, 46),
    ),
    child: Text(label, style: type(15)),
  );

  String get movement => switch (s['movement']) {
    1 => '步行',
    2 => '舱外活动',
    3 => '在座',
    _ => '—',
  };
  Widget get jurisdiction => line('管辖区域', _name(s['jurisdiction']));
  Widget get safeZone => line('禁火区', _flag(s['safe'], '是', '否'), icon: 'safe');

  Widget note(String text, [Color color = dim]) =>
      Text(text, style: type(14, color));
  Widget line(String label, String value, {Color color = ink, String? icon}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          spacing: 9,
          children: [
            if (icon != null) glyph(icon, 18),
            Expanded(flex: 4, child: note(label)),
            Expanded(
              flex: 6,
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: type(16, color),
              ),
            ),
          ],
        ),
      );
  Widget group(List<Widget> children, {double gap = 6}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: gap,
    children: children,
  );
  Widget title(String icon, String text, [String? hint]) =>
      w.cap(icon, text, null, hint);
  Widget feature(String text, {String? hint, Color color = ink}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: fitted(text, w.phone ? 32 : 38, color),
          ),
        ),
        if (hint != null) note(hint),
      ],
    ),
  );
  Widget columns(List<Widget> children, {int hero = 0}) => LayoutBuilder(
    builder: (_, box) {
      final gap = (box.maxWidth * .04).clamp(18.0, 64.0);
      if (box.maxWidth < 630) return group(children, gap: 24);
      Widget row(List<Widget> items) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          for (final item in items)
            Expanded(flex: item == children[hero] ? 12 : 10, child: item),
        ],
      );
      if (children.length == 3 && box.maxWidth < 960) {
        return group([
          children[hero],
          row([...children]..removeAt(hero)),
        ], gap: 24);
      }
      return row(children);
    },
  );
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      constraints: const BoxConstraints(maxWidth: 1580),
      padding: EdgeInsets.symmetric(vertical: w.compact ? 10 : 22),
      child: switch (model.station) {
        'combat' => combat(),
        'engineering' => engineering(),
        'quantum' => quantum(),
        'mission' => mission(),
        'life' => life(),
        'perf' => performance(),
        _ => const SizedBox.shrink(),
      },
    ),
  );

  Widget stock(String key, String label, String icon) {
    final amount = s[key];
    // No inferred capacity or new thresholds. Only the host qualifies low decoys.
    final low =
        key == 'decoy' &&
        amount is num &&
        model.frame.alarms.contains('诱饵弹余量低');
    final color = amount == null
        ? dim
        : low
        ? danger
        : ink;
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          glyph(icon, w.phone ? 22 : 28, low ? danger : ice),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    spacing: 5,
                    children: [note(label), if (low) note('余量低', danger)],
                  ),
                  Text(
                    reading(amount),
                    style: type(w.phone ? 29 : 40, color, FontWeight.bold),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget combat() {
    final weapons = (s['weapons'] as List? ?? const []).whereType<Json>();
    final events = model.live.timeline;
    final shield = group([
      title('combat', '舰体与护盾', s['turret'] == true ? '炮塔' : null),
      SizedBox(
        height: w.phone ? 204 : 305,
        child: ShipInstrument(model.frame, false),
      ),
      if ((s['faces'] as List?)?.isEmpty ?? true) note('未收到可识别的盾面布局'),
      w.percent('ship', '舰体', 'hull'),
      const SizedBox(height: 6),
      w.percent('combat', '总盾', 'shield'),
      if (s['shieldPaused'] == true)
        note('量子状态 · 低盾判断已暂停', warn)
      else
        line('总盾变化 · 估算', reading(s['recovery'], digits: 1, unit: ' 百分点/s')),
    ]);
    final defense = group([
      title('missile', '威胁与对抗措施'),
      Row(
        spacing: 8,
        children: [
          stock('decoy', '诱饵弹', 'decoy'),
          stock('noise', '噪声场', 'signal'),
        ],
      ),
      for (final (key, label, icon) in [
        ('missile', '来袭导弹', 'missile'),
        ('hit', '舰体受击', 'ship'),
        ('prox', '接近警告', 'proximity'),
      ])
        line(
          label,
          _flag(s[key], '! 告警', '未报告威胁'),
          icon: icon,
          color: s[key] == true ? danger : ink,
        ),
    ]);
    final timeline = group([
      title('log', '本屏时间轴', '最近 24 条'),
      if (events.isEmpty) note('本场景暂无新告警或防御事件'),
      for (final event in events)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Wrap(
            spacing: 12,
            children: [
              note(_stamp(event.time)),
              note(event.text, event.alarm ? danger : ink),
            ],
          ),
        ),
    ]);
    final loadout = group([
      title('weapons', '武器编组'),
      line('当前预设', _name(s['preset'])),
      if (weapons.isEmpty) note('未收到武器清单 · 请核对座位和武器模式'),
      for (final gun in weapons)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: group([
            Row(
              spacing: 10,
              children: [
                glyph('weapons'),
                Expanded(child: Text(_name(gun['name']), style: type(18))),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                note(_power(gun['is_powered'])),
                note(_flag(gun['contained_in_preset'], '已编入', '未编入')),
                note(
                  _flag(gun['ready_to_fire'], '✓ 可开火', '不可开火'),
                  gun['ready_to_fire'] == true ? good : dim,
                ),
              ],
            ),
          ]),
        ),
      if (s['turret'] == true)
        line('炮塔夜视', _flag(s['turretNight'], '开启', '关闭')),
      jump('查看动作清单', 'deck'),
    ]);
    if (MediaQuery.sizeOf(context).width < 1020) {
      return group([
        defense,
        shield,
        KeyedSubtree(key: loadoutAnchor, child: loadout),
        timeline,
      ], gap: w.phone ? 10 : 16);
    }
    return columns([
      group([defense, timeline], gap: 12),
      shield,
      KeyedSubtree(key: loadoutAnchor, child: loadout),
    ], hero: 1);
  }

  Widget engineering() {
    final keys = circuits.keys.toList();
    final power = s['power'];
    final known = keys.where((k) => power?[k] is bool).length;
    final on = keys.where((k) => power?[k] == true).length;
    final chosen = circuits[keys[selected]]!;
    String supply(Object? value) => value is bool ? _power(value) : '— 未提供';
    void inspect(int index) => setState(() => selected = index);
    final bus = group([
      title('power', '供电回路', '已供电 / 已知'),
      feature(known == 0 ? '—' : '$on / $known', hint: '未知 ${9 - known} 项'),
      for (int i = 0; i < 9; i += 3)
        Row(
          spacing: 4,
          children: [
            for (int j = i; j < i + 3; j++)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final (label, icon) = circuits[keys[j]]!;
                    final value = power?[keys[j]];
                    return Semantics(
                      selected: selected == j,
                      child: TextButton(
                        key: ValueKey('circuit-$j'),
                        onPressed: () => inspect(j),
                        style: TextButton.styleFrom(
                          backgroundColor: selected == j
                              ? track
                              : const Color(0xff102332),
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: Column(
                          spacing: 6,
                          children: [
                            glyph(icon, 26, selected == j ? ink : ice),
                            fitted(label, 15),
                            fitted(supply(value), 13, switch (value) {
                              true => good,
                              false => danger,
                              _ => dim,
                            }),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      note('仅用于查看，选择回路不会改变供电。'),
    ]);
    final diagram = group([
      title('powerplants', '回路索引', 'BUS / 0${selected + 1}'),
      CircuitMap(selected: selected, onSelect: inspect),
      TweenAnimationBuilder<double>(
        key: ValueKey(selected),
        duration: Duration(milliseconds: widget.motion ? 190 : 0),
        tween: Tween(begin: 0, end: 1),
        builder: (_, v, child) => Opacity(opacity: .55 + .45 * v, child: child),
        child: line(
          '0${selected + 1}  ${chosen.$1}',
          supply(power?[keys[selected]]),
          icon: chosen.$2,
        ),
      ),
      note('编号仅作示意，不代表安装位置、功率或健康度。'),
    ]);
    const signals = [
      ('pwr', '电源'),
      ('wpn', '武器'),
      ('thr', '推进'),
      ('shld', '护盾'),
      ('cool', '冷却'),
      ('qdrv', '量子'),
      ('radr', '雷达'),
      ('misl', '导弹'),
      ('hit', '受击'),
      ('prox', '接近'),
    ];
    bool abnormal((String, String) signal) =>
        switch (s['indicators']?[signal.$1]) {
          2 || 3 || 4 || 5 || 6 => true,
          _ => false,
        };
    final alerts = signals.where(abnormal);
    final lamps = group([
      title('warn', '告警指示灯'),
      for (final (key, label) in alerts) lamp(key, label),
      if (alerts.isEmpty)
        note(
          signals.every((item) => s['indicators']?[item.$1] == 1)
              ? '✓ 全部正常'
              : '暂无异常报告 · 部分状态未知',
        ),
      if (alerts.length < signals.length) ...[
        TextButton(
          onPressed: () => setState(() => showIndicators = !showIndicators),
          child: Text(
            showIndicators ? '收起其余指示灯' : '查看全部指示灯（10）',
            style: type(14, ice),
          ),
        ),
        if (showIndicators)
          for (final (key, label) in signals.where(
            (signal) => !abnormal(signal),
          ))
            lamp(key, label),
      ],
    ], gap: 2);
    final ff = s['feedback'];
    final axes = group([
      title('pad', '力反馈', '阻力 / 阻尼'),
      for (final (groupKey, labels) in [
        ('angular', ['俯仰', '横滚', '偏航']),
        ('linear', ['横移', '纵移', '垂直']),
      ])
        for (final (i, axis) in ['x', 'y', 'z'].indexed)
          line(
            labels[i],
            ['resistance', 'damping']
                .map((k) => reading(ff?[groupKey]?[axis]?[k], digits: 2))
                .join(' / '),
          ),
      for (final (key, label) in [('gunfire', '开火'), ('stick_shaker', '失速振动')])
        line(
          label,
          reading(finite(ff?[key]) == null ? null : ff[key] * 100, unit: '%'),
        ),
      if (ff == null) note('未收到力反馈帧'),
    ]);
    if (MediaQuery.sizeOf(context).width < 1020) {
      return group([
        columns([bus, diagram]),
        columns([lamps, axes]),
      ], gap: 20);
    }
    return columns([
      bus,
      diagram,
      group([lamps, axes], gap: 12),
    ], hero: 1);
  }

  Widget lamp(String key, String label) {
    final state = s['indicators']?[key];
    final (text, color) = switch (state) {
      1 => ('正常', good),
      2 => ('关闭', dim),
      3 => ('轻微 · 闪烁', warn),
      4 => ('轻微', warn),
      5 => ('严重 · 闪烁', danger),
      6 => ('严重', danger),
      _ => ('—', dim),
    };
    return line('${key.toUpperCase()}  $label', text, color: color);
  }

  Widget quantum() {
    final active = ['align', 'travel'].contains(model.frame.mode);
    final fuel = group([
      title('drive', '燃料与消耗'),
      w.percent('drive', '量子燃料', 'quantum'),
      if (s['phase'] != 4)
        line('航段消耗 · 估算', reading(s['trip'], digits: 1, unit: ' 个百分点')),
      if (s['phase'] == 4) note('抵达时刻由本帧时间与游戏 ETA 推算。'),
      if (s['shieldPaused'] == true) note('低盾判断已暂停 · 仍接收威胁告警', warn),
      jurisdiction,
      w.contract(),
      jump('回到综合驾驶舱', 'flight'),
    ], gap: 10);
    final center = active
        ? SizedBox(
            height: (widget.height - 48).clamp(415.0, 625.0),
            child: widget.core,
          )
        : group([
            title('quantum', '量子引擎'),
            line('阶段', switch (s['phase']) {
              1 => '关闭',
              2 => '待机',
              5 => '冷却',
              _ => '—',
            }),
            line('当前位置', _name((s['path'] as List?)?.lastOrNull)),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: glyph('quantum', 84),
              ),
            ),
            for (final (k, label) in [
              ('calibration', '目标校准'),
              ('spool', '引擎启动'),
            ])
              line(label, reading(model.frame.progress(k)?.floor(), unit: '%')),
            note('仅在航行中显示剩余距离和抵达倒计时。'),
          ]);
    return columns([center, fuel]);
  }

  Widget identity() => group([
    title('person', '角色与辖区'),
    jurisdiction,
    safeZone,
    line('身份', w.remote ? '未共享' : _name(s['player'])),
    line('活动', movement),
    line('座位', model.frame.seated ? _name(s['seat']) : '—'),
    line(
      '职责',
      model.frame.seated
          ? switch (s['role']) {
              1 => '驾驶员',
              2 => '炮手',
              3 => '其他船员',
              _ => '—',
            }
          : '—',
    ),
    line('犯罪等级', w.remote ? '未共享' : reading(s['crime']), icon: 'crime'),
    line(
      '余额',
      w.remote
          ? '未共享'
          : s['uec'] is String
          ? '${grouped(s['uec'])} UEC'
          : '—',
      icon: 'credit',
    ),
  ]);
  Widget mission() {
    final task = s['contract'];
    final path = (s['path'] as List? ?? const []).whereType<String>();
    return columns([
      group([
        w.contract(detail: true),
        if (task != null) ...[
          line('委托方', _name(task['giver_name'])),
          if (task['ends_at_unix_ms'] != null)
            line('本地截止', _stamp(task['ends_at_unix_ms'], date: true)),
          if (task['objectives_total'] == 0) note('可见目标 0 项'),
          note('倒计时按最新帧推算，归零不代表任务完成。'),
        ],
        note('只显示游戏内当前追踪的任务。在游戏任务列表切换追踪。'),
      ], gap: 14),
      group([
        title('location', '位置层级'),
        if (path.isEmpty) note('暂无位置数据'),
        for (final (index, name) in path.indexed)
          Padding(
            padding: EdgeInsets.only(
              left: math.min(4, index) * 12.0,
              top: 6,
              bottom: 6,
            ),
            child: Row(
              spacing: 12,
              children: [
                glyph(index == path.length - 1 ? 'location' : 'target', 20),
                Expanded(
                  child: Text(
                    name,
                    style: type(index == path.length - 1 ? 22 : 17),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 20),
        identity(),
      ]),
    ]);
  }

  Widget life() {
    final status = switch (s['aid']) {
      'dead' => '角色死亡 · 等待角色出现或重生',
      'downed' => '角色倒地 · 等待救援',
      'recovered' => '恢复行动能力（推断）',
      _ => s['down'] == true ? '失去行动能力 · 等待救援' : null,
    };
    final vitals = group([
      w.personal(detail: true),
      line('药物影响', switch (s['intoxication']) {
        0 => '清醒',
        1 => '轻微',
        2 => '中毒',
        3 => '过量',
        _ => '—',
      }),
      if (status != null) note('协议没有原地救起事件。行动恢复为体征推断，不代表游戏已确认。'),
    ]);
    final pulse = group([
      title('pulse', '心率趋势', '本屏 · 约 1 Hz'),
      feature(reading(s['heart'], unit: ' BPM'), hint: '实时'),
      HeartTrend(
        key: ValueKey(model.live.generation),
        samples: model.live.pulse.toList(),
        now: s['time'],
      ),
    ]);
    final environment = group([
      title('helmet', '外部环境'),
      feature(reading(s['external'], digits: 1, unit: ' °C'), hint: '外温'),
      line(
        '大气',
        _flag(s['breathable'], '可呼吸', '不可呼吸'),
        color: s['breathable'] == false ? danger : ink,
      ),
      line('气压', reading(s['pressure'], digits: 2, unit: ' atm')),
      line('重力', reading(s['gravity'], digits: 2, unit: ' G')),
      line('活动', movement),
      jurisdiction,
      safeZone,
      note('辐射率为环境原值，不表示累计剂量。'),
    ]);
    final task = w.contract();
    return group([
      if (status != null)
        Text(status, style: type(21, s['down'] == true ? danger : ice)),
      if (s['breathable'] == false) Text('! 大气不可呼吸', style: type(19, danger)),
      if (w.phone) ...[
        vitals,
        environment,
        pulse,
        task,
      ] else
        columns([
          vitals,
          group([pulse, task], gap: 12),
          environment,
        ], hero: 1),
    ], gap: 12);
  }

  Widget performance() {
    final d = s['debug'],
        net = d?['network'],
        server = d?['server'],
        memory = d?['vram'];
    final used = finite(memory?['used_mb']),
        budget = finite(memory?['budget_mb']);
    String ms(dynamic v) => reading(v, digits: 1, unit: ' ms');
    Widget metric(String key, dynamic v, String unit) {
      final diff = model.live.delta[key];
      return feature(
        reading(v, digits: 1, unit: unit),
        hint: diff == null
            ? null
            : diff == 0
            ? '持平'
            : '${diff > 0 ? '↑' : '↓'} ${reading(diff.abs(), digits: 1)}',
      );
    }

    return group([
      columns([
        group([
          title('cpu', '客户端'),
          metric('fps', d?['fps'], ' FPS'),
          for (final (key, label) in [
            ('frame_time_ms', '帧时间'),
            ('main_thread_ms', '主线程'),
            ('render_thread_ms', '渲染线程'),
            ('gpu_ms', 'GPU'),
          ])
            line(label, ms(d?[key])),
          line('显存占用', reading(used, unit: ' MiB')),
          line('显存预算', reading(budget, unit: ' MiB')),
          if (used != null && budget != null && budget > 0)
            w.progress(used / budget * 100, 6),
          if (d != null && (memory == null || d['gpu_ms'] == null))
            note('渲染器可能未报告 GPU 或显存统计。'),
        ]),
        group([
          title('signal', '服务器'),
          metric('server', server?['fps'], ' FPS'),
          line('最短帧', ms(server?['min_frame_time_ms'])),
          line('最长帧', ms(server?['max_frame_time_ms'])),
          line('卡顿次数', reading(server?['hitch_count'])),
          line(
            '分片',
            w.remote ? '未共享' : _name(d?['shard_name'] ?? d?['shard_id']),
          ),
          line('场景', switch (s['game']) {
            1 => '主菜单',
            2 => '载入中',
            3 => '游戏中',
            _ => '—',
          }),
          if (d != null && server == null) note('等待服务器报告统计。'),
        ]),
        group([
          title('ping', '游戏网络延迟'),
          metric('ping', net?['ping_ms'], ' ms'),
          line(
            '丢包率',
            reading(net?['packet_loss_percent'], digits: 2, unit: '%'),
          ),
          line('上行', reading(net?['bits_per_second_out'], unit: ' bit/s')),
          line('下行', reading(net?['bits_per_second_in'], unit: ' bit/s')),
          if (d != null && net == null) note('连接游戏服务器后才可能收到网络统计。'),
          title('link', '本屏接收'),
          line('遥测链路', model.frame.message),
          line('本屏样本数', '#${model.samples}'),
          note('仅计本屏收到的不同时间样本，不是游戏序号或 FPS。未测量链路延迟。'),
        ]),
      ]),
      note(
        d == null
            ? '未收到调试字段 · 请在游戏检查 Game Telemetry Debug Info'
            : '调试数据约每秒更新 · 箭头为相对上一秒的变化量，不代表好坏。— 表示游戏未提供。',
        d == null ? warn : dim,
      ),
    ], gap: 24);
  }
}
