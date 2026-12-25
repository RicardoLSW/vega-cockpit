import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'skyline.dart';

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
