import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'skyline.dart';

const circuits = {
  'powerplants': ('发电机', 'powerplants'),
  'engines': ('引擎', 'engines'),
  'weapons': ('武器', 'weapons'),
  'coolers': ('冷却器', 'cool'),
  'life_support': ('生命维持', 'health'),
  'gravity_generators': ('重力', 'gravity_generators'),
  'sensors': ('传感器', 'ping'),
  'shield_generators': ('盾发生器', 'combat'),
  'shield_emitters': ('盾发射器', 'emit'),
};

// The two wings keep fixed anchors as the central instrument changes. They
// become two columns below the instrument on tablets, then a single reading order.
class Wings {
  Wings(
    this.model, {
    required this.compact,
    required this.phone,
    required this.room,
  });
  final ScreenModel model;
  final bool compact, phone;
  final double room;
  Json get s => model.frame.state;
  String get balance => s['uec'] is String ? '${grouped(s['uec'])} UEC' : '—';
  double get gap => (compact ? 6 : 12) + 7 * room;
  Widget cap(String icon, String label, [String? to, String? note]) {
    final child = Row(
      children: [
        glyph(icon, 21 + 2 * room),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: type(16 + 2 * room).copyWith(letterSpacing: 1.28),
          ),
        ),
        if (note != null)
          Expanded(
            child: Text(
              note,
              style: type(12 + room, dim),
              textAlign: TextAlign.end,
            ),
          ),
        if (to != null) ...[
          const SizedBox(width: 7),
          Text('›', style: type(22, dim)),
        ],
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: phone ? 48 : 44 + 8 * room),
      child: to == null
          ? child
          : TextButton(
              onPressed: () => model.select(to),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: child,
            ),
    );
  }

  Widget progress(Object? value, double h) => SizedBox(
    height: h,
    child: value is num && value.isFinite
        ? LinearProgressIndicator(
            value: (value / 100).clamp(0, 1),
            color: blue,
            backgroundColor: track,
            minHeight: h,
            borderRadius: BorderRadius.circular(6),
          )
        : null,
  );
  Widget percent(String icon, String label, String key, {bool small = false}) {
    final value = s[key];
    final row = Row(
      children: [
        if (small) ...[glyph(icon, 16), const SizedBox(width: 4)],
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: fitted(
              label,
              (small ? (compact ? 13 : 14) : 15) + 2 * room,
              const Color(0xffd3e2e5),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (small ? 48 : 84) + 9 * room),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                text: reading(value),
                style: type((small ? (compact ? 19 : 21) : 23) + 4 * room),
                children: [
                  if (value is num) TextSpan(text: ' %', style: type(12, dim)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    final meter = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        row,
        SizedBox(
          height: compact
              ? 4
              : small
              ? 7
              : 9,
        ),
        progress(value, small ? 5 : 6),
      ],
    );
    return small
        ? meter
        : Row(
            children: [
              glyph(icon, 24),
              const SizedBox(width: 10),
              Expanded(child: meter),
            ],
          );
  }

  // Use the same explanation for pointer hover, touch and keyboard activation.
  // Inspecting an indicator is local; only the chevron changes stations.
  Widget _inspect(String label, Widget child, {String? detail}) => Expanded(
    child: Tooltip(
      message: detail == null ? label : '$label\n$detail',
      excludeFromSemantics: true,
      preferBelow: false,
      verticalOffset: 26,
      textStyle: type(14).copyWith(height: 1.4),
      decoration: BoxDecoration(
        color: const Color(0xff102332),
        border: Border.all(color: track),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () => context
              .findAncestorStateOfType<TooltipState>()
              ?.ensureTooltipVisible(),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          child: Semantics(
            label: label,
            hint: detail,
            excludeSemantics: true,
            child: child,
          ),
        ),
      ),
    ),
  );

  Widget get _reserves {
    Widget reserve(String icon, String label, String key) {
      final value = model.frame.progress(key);
      final text = reading(value, unit: '%');
      return _inspect(
        '$label · ${value == null ? '未知' : text}',
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              glyph(icon, 20 + 2 * room),
              Text(text, style: type(21 + 3 * room, value == null ? dim : ink)),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        reserve('hydrogen', '氢燃料', 'hydrogen'),
        reserve('drive', '量子燃料', 'quantum'),
        reserve('boost', '加力余量', 'boost'),
      ],
    );
  }

  Widget _indicator(String icon, String status) {
    final (color, mark) = switch (status) {
      '已供电' => (good, null),
      '未供电' => (danger, Icons.close),
      '部分供电' => (warn, Icons.contrast),
      _ => (dim, Icons.question_mark),
    };
    return Stack(
      clipBehavior: Clip.none,
      children: [
        glyph(icon, 21 + 2 * room, color),
        if (mark != null)
          Positioned(
            right: -5,
            bottom: -5,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: night,
                shape: BoxShape.circle,
              ),
              child: Icon(mark, color: color, size: 14),
            ),
          ),
      ],
    );
  }

  Widget get _power {
    final data = s['power'];
    final generator = data?['shield_generators'];
    final emitter = data?['shield_emitters'];
    String state(Object? value) => switch (value) {
      true => '已供电',
      false => '未供电',
      _ => '—',
    };
    // VehiclePowerState has two shield feeds but no quantum or tractor feed.
    // Do not infer supply from shield %, fuel, an action ID or seat mode.
    final shield = generator is bool && emitter is bool
        ? (generator == emitter ? state(generator) : '部分供电')
        : '—';
    final quantum = switch ((s['phase'], s['indicators']?['qdrv'])) {
      (1, _) || (_, 2) => '未供电',
      (2 || 3 || 4 || 5, _) || (_, 1) => '已供电',
      _ => '—',
    };
    final feeds = [
      ('武器', 'weapons', state(data?['weapons'])),
      ('引擎', 'engines', state(data?['engines'])),
      ('护盾', 'combat', shield),
      ('量子', 'drive', quantum),
      ('雷达', 'ping', state(data?['sensors'])),
      if (data?['tractor'] is bool) ('牵引', 'target', state(data['tractor'])),
      ('生命维持', 'health', state(data?['life_support'])),
      ('冷却', 'cool', state(data?['coolers'])),
    ];
    final known = feeds.where((f) => f.$3 != '—').length;
    return Row(
      children: [
        for (final (label, icon, status) in feeds)
          _inspect(
            '$label · ${status == '—' ? '未知' : status}',
            _indicator(icon, status),
            detail: switch (label) {
              '护盾' => '发生器：${state(generator)} · 发射器：${state(emitter)}',
              '量子' => '依据量子引擎阶段和指示灯判断',
              '雷达' => '雷达与传感器阵列',
              _ => null,
            },
          ),
        IconButton(
          tooltip: '查看供电回路 · $known / ${feeds.length} 已知',
          onPressed: () => model.select('engineering'),
          icon: const Icon(Icons.chevron_right, color: ice),
        ),
      ],
    );
  }

  Widget get systems => DecoratedBox(
    key: const Key('flight-systems'),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: track)),
    ),
    child: phone
        ? Column(mainAxisSize: MainAxisSize.min, children: [_reserves, _power])
        : Row(
            children: [
              Expanded(flex: 2, child: _reserves),
              const SizedBox(
                height: 24,
                child: VerticalDivider(color: track, width: 24),
              ),
              Expanded(flex: 3, child: _power),
            ],
          ),
  );

  Widget get life => lifeColumn(0);

  // Use the instrument as a minimum, not a fixed height: enlarged text can
  // still grow into the station scroll view. Phones stay compact.
  Widget lifeColumn(
    double height, {
    bool stacked = false,
    bool onFoot = false,
  }) {
    const pairs = [
      [('health', '生命', 'health'), ('oxygen', '血氧', 'oxygen')],
      [('food', '饱食度', 'food'), ('water', '水分', 'water')],
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          cap('helmet', '个人状态'),
          if (stacked) ...[
            for (final pair in pairs)
              for (final (icon, label, key) in pair) percent(icon, label, key),
            const Divider(height: 1, color: track),
          ] else ...[
            SizedBox(height: gap),
            for (final pair in pairs) ...[
              Row(
                spacing: phone
                    ? 26
                    : compact
                    ? 13
                    : 24,
                children: [
                  for (final (icon, label, key) in pair)
                    Expanded(child: percent(icon, label, key, small: true)),
                ],
              ),
              SizedBox(
                height: compact
                    ? 6
                    : phone
                    ? 8
                    : 14,
              ),
            ],
          ],
          for (final (icon, label, value) in [
            ('pulse', '心率', reading(s['heart'], unit: ' BPM')),
            (
              'temperature',
              '体温',
              reading(s['temperature'], digits: 1, unit: ' °C'),
            ),
            if (onFoot)
              (
                'medication',
                '药物影响',
                switch (s['intoxication']) {
                  0 => '清醒',
                  1 => '轻微',
                  2 => '中毒',
                  3 => '过量',
                  _ => '—',
                },
              )
            else
              ('radiation', '环境辐射率', reading(s['radiation'], digits: 3)),
            ('crime', '犯罪等级', reading(s['crime'])),
            ('credit', '余额', balance),
          ]) ...[
            if (stacked && icon == 'crime')
              const Divider(height: 1, color: track),
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: stacked
                    ? (icon == 'credit' ? 48 : 32 + 8 * room)
                    : phone
                    ? 31
                    : (compact ? 23 : 29) + 18 * room,
              ),
              child: Row(
                children: [
                  if (icon == 'medication')
                    Icon(
                      Icons.medication_outlined,
                      size: stacked ? 24 : 17,
                      color: ice,
                    )
                  else if (stacked)
                    SizedBox.square(dimension: 24, child: glyph(icon, 24))
                  else
                    glyph(icon, 17),
                  SizedBox(width: stacked ? 10 : 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 144),
                    child: Text.rich(
                      TextSpan(
                        style: type(
                          stacked ? 15 + 2 * room : 14 + room,
                          const Color(0xffc8dbdb),
                        ),
                        text: label,
                        children: [
                          if (icon == 'radiation')
                            TextSpan(text: '  原值', style: type(12, dim)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: fitted(
                        value,
                        stacked
                            ? 19 + 3 * room
                            : (compact ? 14 : 15) + 2 * room,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String get location {
    final path = (s['path'] as List?)?.join(' / ');
    return path == null || path.isEmpty ? '—' : path;
  }

  Widget get mission {
    final detail = model.frame.unavailable != null;
    final taskGap = phone
        ? 10.0
        : compact
        ? 12.0
        : 16.0;
    final task = s['contract'];
    final end = task?['ends_at_unix_ms'];
    final total = task?['objectives_total'],
        done = task?['objectives_completed'];
    final place = location;
    final dedicated = !phone;
    final heading = cap('navigate', '追踪任务');
    final position = Tooltip(
      message: place,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          glyph('location', 16),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              place,
              style: type(14, dim),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    final valid =
        total is int && total > 0 && done is int && done >= 0 && done <= total;
    final count = valid ? '$done / $total' : '—';
    final title = task?['title'] as String?;
    final giver = task?['giver_name'];
    final titleSize = switch ((title?.length ?? 0) > 12) {
      true => dedicated ? 19 + room : 17.0,
      false when detail && !phone => 24 + 2 * room,
      false => compact || phone ? 20.0 : 23.0,
    };
    final name = Text(
      title == null || title.isEmpty
          ? (task != null
                ? '任务名称 —'
                : s['tracking'] == true
                ? '等待任务详情'
                : '未收到追踪任务')
          : title,
      style: type(titleSize).copyWith(
        letterSpacing: .7,
        height: detail ? null : 1.32,
        shadows: phone ? shadows : null,
      ),
      softWrap: true,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (detail)
          heading
        else
          Row(
            spacing: 8,
            children: [
              Expanded(child: heading),
              Flexible(
                child: Align(alignment: Alignment.centerRight, child: position),
              ),
            ],
          ),
        SizedBox(height: compact ? 2 : 6),
        name,
        if (detail && giver is String && giver.trim().isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: phone ? 4 : 8),
            child: Text('委托方  $giver', style: type(14 + room, dim)),
          ),
        if (task != null) ...[
          SizedBox(height: taskGap),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 3,
            children: [
              Text('当前目标', style: type(13, dim)),
              Text('已完成 $count', style: type(13, dim)),
            ],
          ),
          SizedBox(height: dedicated ? 8 : 4),
          Text(
            task['current_objective']?['text'] ?? '—',
            style: type(dedicated ? 17 + room : 15).copyWith(
              height: dedicated ? 1.45 : 1.35,
              shadows: phone ? shadows : null,
            ),
          ),
          SizedBox(height: taskGap),
          if (valid)
            Row(
              children: [
                for (var i = 0; i < (total <= 12 ? total : 1); i++) ...[
                  if (i != 0) const SizedBox(width: 5),
                  Expanded(
                    child: progress(
                      total <= 12 ? (i < done ? 100 : 0) : 100 * done / total,
                      5,
                    ),
                  ),
                ],
              ],
            ),
          SizedBox(height: taskGap),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 3,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  glyph('clock', 17, dim),
                  Flexible(child: Text(' 本地截止', style: type(13, dim))),
                ],
              ),
              Text(
                end == null ? '无时限' : localStamp(end, date: true),
                style: type(16, warn, FontWeight.w500),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
