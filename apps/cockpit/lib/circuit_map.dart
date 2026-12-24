import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'skyline.dart';
import 'wings.dart';

// Diagram coordinates only. Both ends refer to the ordered 01–09 circuit
// list, never component positions, power flow, or damage reported by the SDK.
Offset _node(Size size, int index) {
  final left = index < 4;
  final row = left ? index + .5 : index - 4;
  return Offset(left ? 26 : size.width - 26, 26 + (size.height - 52) * row / 4);
}

class CircuitMap extends StatelessWidget {
  const CircuitMap({super.key, required this.selected, required this.onSelect});
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 500),
      child: LayoutBuilder(
        builder: (_, box) {
          final size = Size(
            box.maxWidth,
            (box.maxWidth * .88).clamp(266.0, 420.0),
          );
          return SizedBox.fromSize(
            size: size,
            child: CustomPaint(
              painter: _CircuitLines(selected),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: SvgPicture.asset(
                        'art/ship.svg',
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                  for (final (index, circuit) in circuits.values.indexed)
                    Positioned.fromRect(
                      rect: Rect.fromCenter(
                        center: _node(size, index),
                        width: 48,
                        height: 48,
                      ),
                      child: Semantics(
                        selected: selected == index,
                        label: '回路 ${circuit.$1}',
                        child: TextButton(
                          key: ValueKey('index-$index'),
                          onPressed: () => onSelect(index),
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            shape: const CircleBorder(),
                            backgroundColor: selected == index ? warn : track,
                            side: selected == index
                                ? const BorderSide(color: ink, width: 2)
                                : null,
                          ),
                          child: fitted(
                            '0${index + 1}',
                            17,
                            selected == index ? night : ink,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _CircuitLines extends CustomPainter {
  const _CircuitLines(this.selected);
  final int selected;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < circuits.length; i++) {
      final from = _node(size, i);
      final active = i == selected;
      final middle = size.center(Offset.zero);
      canvas.drawPath(
        Path()
          ..moveTo(from.dx, from.dy)
          ..quadraticBezierTo(
            (from.dx + middle.dx) / 2,
            from.dy,
            middle.dx,
            middle.dy,
          ),
        pen
          ..color = active ? warn : track
          ..strokeWidth = active ? 2.5 : 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_CircuitLines oldDelegate) =>
      oldDelegate.selected != selected;
}
