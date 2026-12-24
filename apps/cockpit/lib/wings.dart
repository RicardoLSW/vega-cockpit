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
    required this.remote,
    required this.compact,
    required this.phone,
  });
  final ScreenModel model;
  final bool compact, phone, remote;
  Json get s => model.frame.state;
  double get gap => compact ? 6 : 12;
  Widget cap(String icon, String label, [String? to, String? note]) {
    final child = Row(
      children: [
        glyph(icon, 21),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, style: type(16).copyWith(letterSpacing: 1.28)),
        ),
        if (note != null)
          Expanded(
            child: Text(note, style: type(12, dim), textAlign: TextAlign.end),
          ),
        if (to != null) ...[
          const SizedBox(width: 7),
          Text('›', style: type(22, dim)),
        ],
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: phone ? 48 : 44),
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
              small ? (compact ? 13 : 14) : 15,
              const Color(0xffd3e2e5),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: small ? 48 : 84),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                text: reading(value),
                style: type(small ? (compact ? 19 : 21) : 23),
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

  Widget get stores => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      cap('engines', '推进储备'),
      SizedBox(height: compact ? 5 : 16),
      for (final (icon, label, key) in [
        ('hydrogen', '氢燃料', 'hydrogen'),
        ('drive', '量子燃料', 'quantum'),
        ('boost', '加力余量', 'boost'),
      ])
        Padding(
          padding: EdgeInsets.only(
            bottom: key == 'boost'
                ? 0
                : compact
                ? 5
                : phone
                ? 16
                : 22,
          ),
          child: percent(icon, label, key),
        ),
    ],
  );
  Widget get power {
    final data = s['power'];
    final powered = circuits.keys.where((k) => data?[k] == true).length;
    final known = circuits.keys.where((k) => data?[k] is bool).length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        cap(
          'power',
          '供电回路',
          'engineering',
          known == 9 ? '$powered 项供电' : '$known 项已知',
        ),
        SizedBox(height: gap),
        for (int i = 0; i < 9; i += 3)
          Row(
            children: [
              for (final entry in circuits.entries.skip(i).take(3))
                Expanded(
                  child: SizedBox(
                    height: compact ? 53 : 68,
                    child: Stack(
                      alignment: Alignment.topCenter,
                      children: [
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            glyph(entry.value.$2, compact ? 22 : 24, pale),
                            SizedBox(height: compact ? 5 : 8),
                            Flexible(child: fitted(entry.value.$1, 13, dim)),
                          ],
                        ),
                        Positioned(
                          right: 8,
                          child: Semantics(
                            label: switch (data?[entry.key]) {
                              true => '已供电',
                              false => '未供电',
                              _ => '未知',
                            },
                            child: Text(
                              switch (data?[entry.key]) {
                                true => '✓',
                                false => '!',
                                _ => '—',
                              },
                              style: type(11, switch (data?[entry.key]) {
                                true => good,
                                false => danger,
                                _ => dim,
                              }),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        Text(
          known == 9 && powered == 9 ? '✓ 已供电' : '✓ 已供电   ! 未供电   — 未知',
          style: type(13, dim),
        ),
      ],
    );
  }

  Widget get port => Column(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      stores,
      SizedBox(height: compact ? 6 : 16),
      power,
    ],
  );
  Widget get starboard => Column(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      mission,
      SizedBox(height: compact ? 6 : 16),
      life,
    ],
  );
  Widget get life => personal();
  Widget personal({bool detail = false}) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      cap('helmet', '个人状态', detail ? null : 'life'),
      SizedBox(height: gap),
      for (final pair in [
        [('health', '生命', 'health'), ('oxygen', '血氧', 'oxygen')],
        [('food', '饱食度', 'food'), ('water', '水分', 'water')],
      ]) ...[
        Row(
          children: [
            for (final (icon, label, key) in pair) ...[
              if (icon == pair.last.$1)
                SizedBox(
                  width: phone
                      ? 26
                      : compact
                      ? 13
                      : 24,
                ),
              Expanded(child: percent(icon, label, key, small: true)),
            ],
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
      for (final (icon, label, value) in [
        ('pulse', '心率', reading(s['heart'], unit: ' BPM')),
        (
          'temperature',
          '体温',
          reading(s['temperature'], digits: 1, unit: ' °C'),
        ),
        ('radiation', '环境辐射率', reading(s['radiation'], digits: 3)),
        ('crime', '犯罪等级', remote ? '未共享' : reading(s['crime'])),
        (
          'credit',
          '余额',
          remote
              ? '未共享'
              : s['uec'] == null
              ? '—'
              : '${grouped(s['uec'])} UEC',
        ),
      ])
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: compact
                ? 23
                : phone
                ? 31
                : 29,
          ),
          child: Row(
            children: [
              glyph(icon, 17),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 144),
                child: Text.rich(
                  TextSpan(
                    style: type(14, const Color(0xffc8dbdb)),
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
                  child: fitted(value, compact ? 14 : 15),
                ),
              ),
            ],
          ),
        ),
    ],
  );
  Widget get mission => contract(showPath: true);
  Widget contract({bool detail = false, bool showPath = false}) {
    final task = s['contract'];
    final end = task?['ends_at_unix_ms'], time = s['time'];
    final total = task?['objectives_total'],
        done = task?['objectives_completed'];
    final location = (s['path'] as List?)?.join('　/　');
    final valid =
        total is int && total > 0 && done is int && done >= 0 && done <= total;
    final count = valid ? '$done / $total' : '—';
    final title = task?['title'] as String?;
    final name = Text(
      title == null || title.isEmpty
          ? (task != null
                ? '任务名称 —'
                : s['tracking'] == true
                ? '等待任务详情'
                : '未收到追踪任务')
          : title,
      style: type(
        (title?.length ?? 0) > 12
            ? 17
            : compact
            ? 18
            : phone
            ? 20
            : 23,
      ).copyWith(letterSpacing: .7),
      maxLines: detail ? null : 2,
      overflow: detail ? null : TextOverflow.ellipsis,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        cap('navigate', '追踪任务', detail ? null : 'mission'),
        SizedBox(height: compact ? 4 : 9),
        if (showPath)
          Row(
            children: [
              glyph('location', 17),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  location == null || location.isEmpty ? '—' : location,
                  style: type(14, dim),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        SizedBox(height: gap),
        if (detail || showPath)
          name
        else
          InkWell(
            onTap: () => model.select('mission'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Align(alignment: Alignment.centerLeft, child: name),
            ),
          ),
        if (task != null) ...[
          SizedBox(height: compact ? 7 : 15),
          Text('已完成 $count', style: type(13, dim)),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text('当前目标', style: type(13, dim)),
              Expanded(
                child: Text(
                  task['current_objective']?['text'] ?? '—',
                  style: type(15),
                  maxLines: detail ? null : 2,
                  overflow: detail ? null : TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          SizedBox(height: gap),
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
          SizedBox(height: gap),
          Tooltip(
            message: '根据任务截止和最新帧时间推算',
            child: Row(
              children: [
                glyph('clock', 17, dim),
                Text(' 距截止', style: type(13, dim)),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        end == null
                            ? '无时限'
                            : end is num && time is num
                            ? clock(
                                ((end - time) / 1000).clamp(0, double.infinity),
                              )
                            : '—',
                        style: type(
                          19,
                          warn,
                          FontWeight.w500,
                        ).copyWith(letterSpacing: .6),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
