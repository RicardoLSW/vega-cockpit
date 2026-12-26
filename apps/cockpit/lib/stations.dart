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

/// The outer panel owns scrolling, alarms, safe areas and station navigation.
/// Columns collapse in reading order. No secondary subscriptions per station.
class LiveStation extends StatefulWidget {
  const LiveStation(
    this.wings,
    this.motion, {
    required this.tablet,
    required this.height,
    super.key,
  });
  final Wings wings;
  final double height;
  final bool motion, tablet;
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
  bool? indicatorsExpanded;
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

  double get room => w.room;
  double get sectionGap => 16 + 12 * room;
  double get verticalPadding => 8 + 12 * room;
  Widget note(String text, [Color color = dim]) =>
      Text(text, style: type(14 + room, color));
  Widget line(
    String label,
    String value, {
    Color color = ink,
    String? icon,
    bool dense = false,
  }) => Container(
    constraints: BoxConstraints(minHeight: dense ? 32 : 32 + 16 * room),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Color(0x552b465e))),
    ),
    child: Row(
      spacing: 9,
      children: [
        if (icon != null) glyph(icon, 18 + 3 * room),
        Expanded(flex: 4, child: note(label)),
        Expanded(
          flex: 6,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: type(16 + 2 * room, color),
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
    padding: EdgeInsets.symmetric(vertical: 8 + 9 * room),
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: fitted(text, w.phone ? 32 : 38 + 16 * room, color),
          ),
        ),
        if (hint != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: note(hint),
          ),
      ],
    ),
  );
  Widget columns(List<Widget> children, {int? hero}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: widget.tablet ? 28 : 32 + 12 * room,
    children: [
      for (final (index, child) in children.indexed)
        Expanded(flex: index == hero ? 12 : 10, child: child),
    ],
  );

  Widget pairs(Widget first, Widget second, Widget third, Widget fourth) =>
      group(
        w.phone
            ? [first, second, third, fourth]
            : [
                columns([first, second]),
                columns([third, fourth]),
              ],
        gap: sectionGap,
      );
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      constraints: const BoxConstraints(maxWidth: 1800),
      padding: EdgeInsets.symmetric(vertical: verticalPadding),
      child: switch (model.station) {
        'combat' => combat(),
        'engineering' => engineering(),
        'flight' => onFoot(),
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
          glyph(icon, w.phone ? 22 : 28 + 6 * room, low ? danger : ice),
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
                    style: type(
                      w.phone ? 29 : 40 + 18 * room,
                      color,
                      FontWeight.bold,
                    ),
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
        height: w.phone
            ? 204
            : widget.tablet
            ? 266 + 60 * room
            : 305 + 136 * room,
        child: ShipInstrument(model.frame, false),
      ),
      if ((s['faces'] as List?)?.isEmpty ?? true) note('未收到可识别的盾面布局'),
      w.percent('ship', '舰体', 'hull'),
      const SizedBox(height: 6),
      w.percent('combat', '总盾', 'shield'),
      if (s['shieldPaused'] == true) note('量子状态 · 低盾判断已暂停', warn),
    ]);
    final defense = group([
      title('missile', '威胁与对抗措施'),
      Padding(
        padding: EdgeInsets.symmetric(vertical: 14 * room),
        child: Row(
          spacing: 8,
          children: [
            stock('decoy', '诱饵弹', 'decoy'),
            stock('noise', '噪声场', 'signal'),
          ],
        ),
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
              note(localStamp(event.time)),
              note(event.text, event.alarm ? danger : ink),
            ],
          ),
        ),
    ]);
    Widget weapon(Json gun) {
      final name = Row(
        spacing: 10,
        children: [
          glyph('weapons', 20 + 4 * room),
          Expanded(child: Text(_name(gun['name']), style: type(18 + 3 * room))),
        ],
      );
      final flags = Wrap(
        alignment: widget.tablet ? WrapAlignment.end : WrapAlignment.start,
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
      );
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 10 + 12 * room),
        child: widget.tablet
            ? Row(
                spacing: 16,
                children: [
                  Expanded(child: name),
                  Expanded(child: flags),
                ],
              )
            : group([name, flags]),
      );
    }

    final loadout = group([
      title('weapons', '武器编组'),
      line('当前预设', _name(s['preset'])),
      if (weapons.isEmpty) note('未收到武器清单 · 请核对座位和武器模式'),
      for (final gun in weapons) weapon(gun),
      if (s['turret'] == true)
        line('炮塔夜视', _flag(s['turretNight'], '开启', '关闭')),
      if (model.frame.unavailable == null) jump('前往驾驶舱操控', 'flight'),
    ]);
    final guns = KeyedSubtree(key: loadoutAnchor, child: loadout);
    if (w.phone || widget.tablet) {
      return group([
        if (w.phone) ...[defense, shield] else columns([defense, shield]),
        guns,
        timeline,
      ], gap: sectionGap);
    }
    return columns([
      group([defense, timeline], gap: sectionGap),
      shield,
      guns,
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
                          padding: EdgeInsets.symmetric(
                            vertical: 12 + 12 * room,
                            horizontal: 2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          side: selected == j
                              ? const BorderSide(color: ice)
                              : null,
                        ),
                        child: Column(
                          spacing: 6,
                          children: [
                            glyph(
                              icon,
                              26 + 5 * room,
                              selected == j ? ink : ice,
                            ),
                            fitted(label, 15 + room),
                            fitted(supply(value), 13 + room, switch (value) {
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
    // On tablets the lamps have their own column alongside the eight axes.
    final showIndicators = indicatorsExpanded ?? widget.tablet;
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
          onPressed: () => setState(() => indicatorsExpanded = !showIndicators),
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
    if (w.phone || widget.tablet) return pairs(bus, diagram, lamps, axes);
    return columns([
      bus,
      diagram,
      group([lamps, axes], gap: sectionGap),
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
    return line(
      '${key.toUpperCase()}  $label',
      text,
      color: color,
      dense: widget.tablet,
    );
  }

  Widget onFoot() {
    final status = switch (s['aid']) {
      'dead' => '角色死亡 · 等待角色出现或重生',
      'downed' => '角色倒地 · 等待救援',
      'recovered' => '恢复行动能力（推断）',
      _ => s['down'] == true ? '失去行动能力 · 等待救援' : null,
    };
    final breathable = s['breathable'];
    final (air, airColor) = switch (breathable) {
      true => ('大气可呼吸', good),
      false => ('大气不可呼吸', danger),
      _ => ('大气未知', dim),
    };
    final notices = [
      if (status != null)
        Text(status, style: type(21, s['down'] == true ? danger : ice)),
      if (breathable == false) Text('! 大气不可呼吸', style: type(19, danger)),
    ];
    // Reserve the first screen for the current objective and safety readings.
    // These are minimums: more text or an expanded sample table scrolls naturally.
    final height = (widget.height - 2 * verticalPadding - notices.length * 40)
        .clamp(0.0, 1100.0);
    final tablet = widget.tablet;
    final top = w.phone ? 0.0 : height * (tablet ? .54 : .45);
    Widget band(Widget child, double minHeight) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: child,
    );
    final vitals = w.lifeColumn(
      w.phone
          ? 0
          : tablet
          ? top
          : height,
      stacked: !w.phone && (!tablet || top >= 440),
      onFoot: true,
    );
    final pulse = group([
      title('pulse', '心率趋势', '本屏 · 约 1 Hz'),
      HeartTrend(
        key: ValueKey(model.live.generation),
        samples: model.live.pulse.toList(),
        now: s['time'],
        plotHeight: w.phone ? 126 : (height - top - 210).clamp(110.0, 240.0),
      ),
    ]);
    final environment = group([
      Row(
        spacing: 8,
        children: [
          Expanded(child: title('temperature', '外部环境')),
          Expanded(
            child: Text(
              air,
              textAlign: TextAlign.end,
              style: type(15 + room, airColor),
            ),
          ),
        ],
      ),
      line('外部温度', reading(s['external'], digits: 1, unit: ' °C')),
      line('气压', reading(s['pressure'], digits: 2, unit: ' atm')),
      line('重力', reading(s['gravity'], digits: 2, unit: ' G')),
      line('环境辐射率', reading(s['radiation'], digits: 3)),
      note('辐射率为环境原值，不表示累计剂量。'),
    ]);
    final region = group([
      title('location', '所在区域'),
      Text(w.location, style: type(20 + 2 * room)),
      line('活动', movement),
      jurisdiction,
      safeZone,
    ], gap: w.phone || tablet ? 6 : 12 + 10 * room);
    final task = w.mission;
    return group([
      ...notices,
      if (w.phone)
        group([vitals, task, environment, region, pulse], gap: sectionGap)
      else if (tablet)
        pairs(
          vitals,
          group([environment, region], gap: sectionGap),
          pulse,
          task,
        )
      else
        columns([
          vitals,
          group([band(task, top), pulse]),
          group([band(environment, top), region]),
        ], hero: 1),
      if (status != null) note('协议没有原地救起事件。行动恢复为体征推断，不代表游戏已确认。'),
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
    Widget metric(String label, String key, Object? v, String unit) {
      final value = reading(v, digits: 1, unit: unit);
      final diff = model.live.delta[key];
      final hint = diff == null
          ? null
          : diff == 0
          ? '持平'
          : '${diff > 0 ? '↑' : '↓'} ${reading(diff.abs(), digits: 1)}';
      if (!w.phone) return feature(value, hint: hint);
      return Expanded(
        child: Column(
          spacing: 6,
          children: [
            fitted(label, 14, dim),
            fitted(value, 24),
            if (hint != null) fitted(hint, 14, dim),
          ],
        ),
      );
    }

    final fps = metric('客户端', 'fps', d?['fps'], ' FPS');
    final serverFps = metric('服务器', 'server', server?['fps'], ' FPS');
    final ping = metric('游戏网络延迟', 'ping', net?['ping_ms'], ' ms');
    final client = group([
      title('cpu', w.phone ? '帧时间与显存' : '客户端'),
      if (!w.phone) fps,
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
    ]);
    final host = group([
      title('signal', w.phone ? '服务器状态' : '服务器'),
      if (!w.phone) serverFps,
      line('最短帧', ms(server?['min_frame_time_ms'])),
      line('最长帧', ms(server?['max_frame_time_ms'])),
      line('卡顿次数', reading(server?['hitch_count'])),
      line('分片', _name(d?['shard_name'] ?? d?['shard_id'])),
      line('场景', switch (s['game']) {
        1 => '主菜单',
        2 => '载入中',
        3 => '游戏中',
        _ => '—',
      }),
      if (d != null && server == null) note('等待服务器报告统计。'),
    ]);
    final network = group([
      title('ping', w.phone ? '网络收发' : '游戏网络延迟'),
      if (!w.phone) ping,
      line('丢包率', reading(net?['packet_loss_percent'], digits: 2, unit: '%')),
      line('上行', reading(net?['bits_per_second_out'], unit: ' bit/s')),
      line('下行', reading(net?['bits_per_second_in'], unit: ' bit/s')),
      if (d != null && net == null) note('连接游戏服务器后才可能收到网络统计。'),
    ]);
    final local = [
      line('遥测链路', model.frame.message),
      line('本屏样本数', '#${model.samples}'),
      note('仅计本屏收到的不同时间样本，不是游戏序号或 FPS。未测量链路延迟。'),
    ];
    final stacked = w.phone || widget.tablet;
    final receiver = group([
      title('link', '本屏接收'),
      if (stacked) ...local else columns(local),
    ]);
    return group([
      if (d == null) note('未收到调试字段 · 请在游戏检查 Game Telemetry Debug Info', warn),
      if (w.phone)
        Row(
          spacing: 8,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [fps, serverFps, ping],
        ),
      if (stacked)
        pairs(client, host, network, receiver)
      else ...[
        columns([client, host, network]),
        receiver,
      ],
      if (d != null) note('调试数据约每秒更新 · 箭头为相对上一秒的变化量，不代表好坏。— 表示游戏未提供。'),
    ], gap: sectionGap);
  }
}
