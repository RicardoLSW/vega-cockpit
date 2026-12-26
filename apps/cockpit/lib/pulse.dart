import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, setEquals;

import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'skyline.dart';

/// The plot and its table share a frozen snapshot. The current BPM above
/// them remains live. A scene change replaces the widget, including selection.
class HeartTrend extends StatefulWidget {
  const HeartTrend({
    super.key,
    required this.samples,
    required this.now,
    this.plotHeight = 126,
  });
  final double plotHeight;
  final int? now;
  final List<Sample> samples;
  @override
  State<HeartTrend> createState() => _HeartTrendState();
}

class _HeartTrendState extends State<HeartTrend> {
  List<Sample>? frozen;
  int? cursor;
  bool table = false;
  List<Sample> get rows => frozen ?? widget.samples;
  void inspect(int index) => setState(() {
    if (index == rows.length - 1) {
      frozen = null;
      cursor = null;
    } else {
      frozen ??= widget.samples;
      cursor = index;
    }
  });
  String label(Sample row) {
    final stamp = DateTime.fromMillisecondsSinceEpoch(row.time)
        .toString()
        .substring(11, 19);
    return '$stamp   ${reading(row.bpm, unit: ' BPM')}';
  }

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty || !rows.any((p) => p.bpm != null)) {
      return Text('等待心率样本', style: type(15, dim));
    }
    final index = cursor ?? rows.length - 1;
    final reference = frozen == null ? widget.now : rows.last.time;
    final age = reference == null
        ? null
        : (reference - rows[index].time) / 1000;
    final values = rows.map((e) => e.bpm).whereType<double>();
    final low = math.max(0.0, values.reduce(math.min) - 5),
        high = values.reduce(math.max) + 5;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            Text(
              '${cursor == null ? '最近采样' : '检查'}　${label(rows[index])}',
              style: type(15),
            ),
            if (age != null && age >= 0)
              Text(
                '${frozen == null ? '距当前帧' : '距冻结末帧'} ${reading(age, digits: 1)} 秒',
                style: type(13, dim),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          spacing: 8,
          children: [
            SizedBox(
              height: widget.plotHeight,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final value in [high, (high + low) / 2, low])
                    Flexible(child: fitted(reading(value), 12, dim)),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) {
                  void seek(double x) => inspect(
                    (x.clamp(0, box.maxWidth) /
                            box.maxWidth *
                            (rows.length - 1))
                        .round(),
                  );
                  return Semantics(
                    label: '心率趋势，纵轴 BPM，横轴从旧到新',
                    value: label(rows[index]),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) => seek(d.localPosition.dx),
                      onHorizontalDragUpdate: (d) => seek(d.localPosition.dx),
                      child: SizedBox(
                        height: widget.plotHeight,
                        child: CustomPaint(
                          painter: SamplePlot(
                            rows.map((s) => s.bpm).toList(),
                            index,
                            low,
                            high,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        Text('BPM · 从旧到新 · 拖动查看样本', style: type(13, dim)),
        if (rows.length > 1)
          Slider(
            value: index.toDouble(),
            max: (rows.length - 1).toDouble(),
            divisions: rows.length - 1,
            onChanged: (v) => inspect(v.round()),
            semanticFormatterCallback: (v) => label(rows[v.round()]),
          ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            TextButton(
              onPressed: () => setState(() => table = !table),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(
                    table ? Icons.expand_more : Icons.chevron_right,
                    size: 18,
                    color: ice,
                  ),
                  Text(table ? '收起样本' : '样本表'),
                ],
              ),
            ),
            if (frozen != null)
              TextButton(
                onPressed: () => inspect(rows.length - 1),
                child: const Text('回到实时'),
              ),
          ],
        ),
        if (table)
          for (final (i, row) in rows.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '${i == index ? '›  ' : '   '}${label(row)}',
                style: type(14, i == index ? ink : dim),
              ),
            ),
      ],
    );
  }
}

class SamplePlot extends CustomPainter {
  const SamplePlot(
    this.rows,
    this.index,
    this.low,
    this.high, {
    this.breaks = const {},
  });
  final List<double?> rows;
  final Set<int> breaks;
  final int index;
  final double low, high;
  @override
  void paint(Canvas canvas, Size size) {
    final guide = Paint()..color = track;
    for (final y in [6.0, size.height / 2, size.height - 6]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), guide);
    }
    final mark = Paint()
      ..color = blue
      ..strokeWidth = 2;
    double x(int i) => rows.length == 1
        ? size.width / 2
        : 5 + (size.width - 10) * i / (rows.length - 1);
    canvas.drawLine(
      Offset(x(index), 6),
      Offset(x(index), size.height - 6),
      Paint()..color = dim,
    );
    Offset? last;
    for (final (i, n) in rows.indexed) {
      if (breaks.contains(i)) last = null;
      if (n == null) {
        last = null;
        continue;
      }
      final point = Offset(
        x(i),
        6 + (size.height - 12) * (high - n) / (high - low),
      );
      if (last != null) canvas.drawLine(last, point, mark);
      if (i == index || last == null) {
        canvas.drawCircle(point, 4, Paint()..color = ice);
      }
      last = point;
    }
  }

  @override
  bool shouldRepaint(SamplePlot old) =>
      index != old.index ||
      low != old.low ||
      high != old.high ||
      !listEquals(rows, old.rows) ||
      !setEquals(breaks, old.breaks);
}
