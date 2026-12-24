import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'skyline.dart';
import 'wings.dart';

const switches = {
  'gear': ('起落架', '放下', '收起'),
  'doors': ('舱门', '打开', '关闭'),
  'lock': ('门锁', '已锁', '解锁'),
  'lights': ('外部灯光', '开启', '关闭'),
  'cruise': ('巡航', '开启', '关闭'),
  'coupled': ('耦合', '开启', '关闭'),
  'night': ('夜视', '开启', '关闭'),
  'gsafe': ('过载保护', '开启', '关闭'),
  'limit': ('速度限制', '开启', '关闭'),
};
final _options = {
  for (final e in switches.entries) e.key: (e.value.$1, e.key),
  ...circuits,
  'decoy': ('诱饵弹', 'decoy'),
  'noise': ('噪声场', 'ping'),
};

Future<void> editStrip(BuildContext context, ScreenModel model) async {
  final selected = model.slots.toList();
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        title: const Text('状态栏 · 选择 1–8 项'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('只改本屏显示，不创建动作。按选择顺序排列。', style: type(14, dim)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final e in _options.entries)
                      FilterChip(
                        label: Text(e.value.$1),
                        selected: selected.contains(e.key),
                        onSelected:
                            !selected.contains(e.key) && selected.length >= 8
                            ? null
                            : (checked) => refresh(() {
                                if (checked) {
                                  selected.add(e.key);
                                } else {
                                  selected.remove(e.key);
                                }
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  selected.isEmpty
                      ? '至少选一项'
                      : selected.map((k) => _options[k]!.$1).join(' / '),
                  style: type(13, ice),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: selected.isEmpty
                ? null
                : () {
                    model.setSlots(selected);
                    Navigator.pop(context);
                  },
            child: const Text('保存布局'),
          ),
        ],
      ),
    ),
  );
}

class StatusStrip extends StatelessWidget {
  const StatusStrip(this.model, {super.key});
  final ScreenModel model;
  String value(String k) {
    final f = model.frame;
    if (!f.seated) return '—';
    if (circuits.containsKey(k)) {
      return switch (f.state['power']?[k]) {
        true => '已供电',
        false => '未供电',
        _ => '—',
      };
    }
    if (switches[k] case final options?) {
      return switch (f.state['switches']?[k]) {
        true => options.$2,
        false => options.$3,
        _ => '—',
      };
    }
    return reading(f.number(k));
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final rows = w < 760 && model.slots.length > 4 ? 2 : 1;
    final small = w < 960;
    final compact = model.frame.alarms.isNotEmpty && w > 680;
    return Container(
      height: rows == 2
          ? 100
          : compact
          ? 50
          : 62,
      padding: EdgeInsets.symmetric(horizontal: small ? 5 : 14),
      decoration: BoxDecoration(
        color: const Color(0xe80c1a27),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              children: [
                for (var r = 0; r < rows; r++)
                  Expanded(
                    child: Row(
                      children: [
                        for (final key
                            in model.slots.skip(r * 4).take(rows == 2 ? 4 : 8))
                          Expanded(
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  children: [
                                    if (!small) ...[
                                      glyph(
                                        _options[key]!.$2,
                                        22,
                                        const Color(0xffb3d4f0),
                                      ),
                                      const SizedBox(width: 10),
                                    ],
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _options[key]!.$1,
                                          style: type(12, dim),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(value(key), style: type(14)),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: '自定义状态栏',
            onPressed: () => editStrip(context, model),
            icon: glyph('settings', 21, pale),
          ),
        ],
      ),
    );
  }
}

class Brief extends StatelessWidget {
  const Brief(this.f, {super.key});
  final Frame f;
  @override
  Widget build(BuildContext context) {
    final s = f.state;
    final weapons = s['weapons'] as List?;
    final ready =
        weapons != null &&
            weapons.isNotEmpty &&
            weapons.every((e) => e['ready_to_fire'] is bool)
        ? '${weapons.where((e) => e['ready_to_fire'] == true).length} / ${weapons.length} 可开火'
        : '—';
    final warnings = [s['missile'], s['hit'], s['prox']];
    final threat = switch (f.mode) {
      'align' || 'travel' => '量子态 · 暂停低盾提示',
      _ =>
        warnings.contains(true)
            ? '报告威胁'
            : warnings.every((v) => v == false)
            ? '未报告威胁'
            : '威胁 —',
    };
    final info = [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          glyph('combat', 17),
          const SizedBox(width: 5),
          Flexible(child: Text(threat, style: type(13, dim))),
        ],
      ),
      Text.rich(
        TextSpan(
          style: type(13, dim),
          text: '预设 ${s['preset'] ?? '—'}　 ',
          children: [TextSpan(text: ready, style: type(13))],
        ),
      ),
      Text.rich(
        TextSpan(
          style: type(13, dim),
          text: '大气密度 ',
          children: [
            TextSpan(
              text: reading(f.number('density'), digits: 2, unit: ' kg/m³'),
              style: type(13),
            ),
          ],
        ),
      ),
      Text.rich(
        TextSpan(
          style: type(13, dim),
          children: [
            const TextSpan(text: '客户端 '),
            TextSpan(
              text: reading(s['debug']?['fps'], unit: ' FPS'),
              style: type(13),
            ),
            const TextSpan(text: '　网络 '),
            TextSpan(
              text: reading(s['debug']?['network']?['ping_ms'], unit: ' ms'),
              style: type(13),
            ),
          ],
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (_, box) => box.maxWidth < 670
          ? Wrap(spacing: 14, runSpacing: 9, children: info)
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Flexible(
                    flex: 5,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          spacing: box.maxWidth > 900 ? 26 : 12,
                          children: info.take(3).toList(),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(fit: BoxFit.scaleDown, child: info.last),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
