import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'skyline.dart';

/// Only the middle column is exchanged. Flight/landing share three strips;
/// alignment and travel instead occupy the entire central instrument.
class FlightInstrument extends StatefulWidget {
  const FlightInstrument(
    this.f, {
    super.key,
    required this.motion,
    required this.remote,
    required this.openQuantum,
  });
  final Frame f;
  final VoidCallback? openQuantum;
  final bool motion, remote;
  @override
  State<FlightInstrument> createState() => _FlightState();
}

class _FlightState extends State<FlightInstrument> {
  bool shields = false;
  Frame get f => widget.f;
  Object identity(Frame sample) => (
    sample.state['key'],
    sample.state['ship'],
    sample.state['role'],
    sample.state['seat'],
    sample.mode,
  );
  @override
  void didUpdateWidget(FlightInstrument old) {
    super.didUpdateWidget(old);
    if (identity(old.f) != identity(f)) shields = false;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final phone = width <= 680, tablet = width > 680 && width < 1020;
    final compact = MediaQuery.sizeOf(context).height <= 850;
    final near = f.mode == 'approach', landing = near && !shields;
    final liveMotion = widget.motion && f.alarms.isEmpty;
    Widget tape(String name, String key, double step) {
      final value = f.number(key);
      return _Tape(
        key: ValueKey((identity(f), name, value == null, liveMotion)),
        name: name,
        value: value,
        step: step,
        ms: liveMotion && f.state['key'] != null
            ? (widget.remote ? 130 : 65)
            : 0,
      );
    }

    final quantum = f.mode == 'align' || f.mode == 'travel';
    return TweenAnimationBuilder<double>(
      key: ValueKey((f.mode, shields)),
      duration: Duration(milliseconds: liveMotion ? 285 : 0),
      tween: Tween(begin: 0, end: 1),
      curve: timing,
      builder: (_, v, child) => Transform.translate(
        offset: Offset(0, 8 * (1 - v)),
        child: Transform.scale(scale: .98 + v * .02, child: child),
      ),
      child: quantum
          ? _Planet(f, widget.openQuantum)
          : Column(
              children: [
                SizedBox(
                  height: phone
                      ? 55
                      : tablet
                      ? 54
                      : compact
                      ? 55
                      : (MediaQuery.sizeOf(context).height * .069).clamp(
                          53,
                          65,
                        ),
                  width: 640,
                  child: tape('航向', 'heading', 1),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (_, box) {
                      final side = box.maxWidth * (phone ? .215 : .18);
                      final high = math.min(
                        box.maxHeight * (compact || tablet ? 1 : .94),
                        tablet ? 325.0 : 426.0,
                      );
                      return Row(
                        children: [
                          SizedBox(
                            width: side,
                            height: high,
                            child: tape('速度', 'speed', near ? 2 : 10),
                          ),
                          Expanded(child: ShipInstrument(f, landing)),
                          SizedBox(
                            width: side,
                            height: high,
                            child: tape('雷达高度', 'radar', near ? 2 : 20),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                SizedBox(
                  height: phone
                      ? 11
                      : tablet
                      ? 3
                      : compact
                      ? 6
                      : 12,
                ),
                _Minor([
                  ('vertical', '垂直速度', _signed(f.number('vertical')), 'm/s'),
                  (
                    'altitude',
                    '海拔',
                    grouped(reading(f.number('altitude'))),
                    'm',
                  ),
                  (
                    'gravity_generators',
                    '过载',
                    reading(f.number('g'), digits: 1),
                    'G',
                  ),
                ], approach: near),
                SizedBox(
                  height: near
                      ? 48
                      : phone || tablet
                      ? 36
                      : 44,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (f.state['phase'] == 5)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text('量子冷却', style: type(13, ice)),
                        ),
                      if (near)
                        TextButton(
                          onPressed: () => setState(() => shields = !shields),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            backgroundColor: const Color(0xff20363b),
                          ),
                          child: Text(
                            shields ? '返回进近' : '查看护盾',
                            style: type(13, ice),
                          ),
                        ),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            children: [
                              for (final (k, label, icon) in [
                                ('hull', '舰体', 'ship'),
                                ('shield', '总盾', 'combat'),
                                ('decoy', '诱饵弹', 'decoy'),
                                ('noise', '噪声场', 'ping'),
                              ])
                                Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: phone
                                        ? 6
                                        : tablet
                                        ? 7
                                        : width * .0115,
                                  ),
                                  child: Row(
                                    children: [
                                      if (!phone) ...[
                                        glyph(icon, 17),
                                        const SizedBox(width: 5),
                                      ],
                                      Text(
                                        label,
                                        style: type(phone ? 12 : 14, dim),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        k == 'shield' || k == 'hull'
                                            ? reading(f.number(k), unit: '%')
                                            : f.number(k) == null
                                            ? '—'
                                            : reading(f.number(k))
                                                  .padLeft(2, '0'),
                                        style: type(phone ? 12 : 14),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

String _signed(double? n) =>
    n == null ? '—' : '${n > 0 ? '+' : ''}${n.toStringAsFixed(1)}';

class _Minor extends StatelessWidget {
  const _Minor(this.values, {this.approach = false});
  final List<(String, String, String, String)> values;
  final bool approach;
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final mobile = w <= 680;
    final size = mobile ? 19.0 : (w * .0225).clamp(25.0, 43.0);
    return FractionallySizedBox(
      widthFactor: mobile ? 1 : .92,
      child: Row(
        children: [
          for (final (icon, label, value, unit) in values)
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (w >= 370) ...[
                          glyph(icon, 16),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          label,
                          style: type(
                            mobile ? 13 : 14,
                            const Color(0xffc3d3de),
                          ).copyWith(shadows: shadows),
                        ),
                      ],
                    ),
                    SizedBox(height: mobile ? 3 : 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          value,
                          style: type(
                            size,
                            approach && icon == 'vertical' ? warn : ink,
                            FontWeight.w500,
                          ).copyWith(shadows: shadows),
                        ),
                        if (unit.isNotEmpty && value != '—')
                          Text(' $unit', style: type(mobile ? 12 : 14, dim)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// The labels and the scrolling marks use the same interpolated sample. No
// extrapolation through unknowns, changes of seat, alarms or stream breaks.
class _Tape extends StatefulWidget {
  const _Tape({
    super.key,
    required this.value,
    required this.name,
    required this.step,
    required this.ms,
  });
  final double? value;
  final double step;
  final String name;
  final int ms;
  @override
  State<_Tape> createState() => _TapeState();
}

class _TapeState extends State<_Tape> with SingleTickerProviderStateMixin {
  late final AnimationController anim = AnimationController(
    vsync: this,
    value: 1,
  );
  late double? from = widget.value;
  bool get compass => widget.name == '航向';
  double? value(_Tape t) {
    final a = from, b = t.value;
    if (a == null || b == null || t.ms == 0) return b;
    return lerpDouble(a, compass ? a + shortArc(a, b) : b, anim.value);
  }

  @override
  void didUpdateWidget(_Tape old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    from = value(old);
    if (widget.ms > 0) {
      anim.duration = Duration(milliseconds: widget.ms);
      anim.forward(from: 0);
    }
  }

  @override
  void dispose() {
    anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width <= 680;
    final left = widget.name == '速度';
    final unit = compass
        ? ''
        : widget.value == null
        ? '未提供'
        : left
        ? 'm/s'
        : 'm';
    final rail = RepaintBoundary(
      child: LayoutBuilder(
        builder: (_, box) {
          final width = compass ? (box.maxWidth < 500 ? 400.0 : 640.0) : 116.0;
          return FittedBox(
            child: SizedBox(
              width: width,
              height: compass ? 62 : 268,
              child: AnimatedBuilder(
                animation: anim,
                builder: (_, child) {
                  final n = value(widget);
                  final text = compass && n != null
                      ? '${(n.round() % 360).toString().padLeft(3, '0')}°'
                      : reading(n);
                  return Semantics(
                    label: widget.name,
                    value: '$text $unit',
                    excludeSemantics: true,
                    child: CustomPaint(
                      painter: _Scale(n, widget.step, compass, left, phone),
                      child: Stack(
                        children: [
                          Positioned(
                            left: compass
                                ? width / 2 - 43
                                : left
                                ? 6
                                : 24,
                            top: compass ? 3 : 110,
                            width: 86,
                            height: compass ? 38 : 48,
                            child: Center(
                              child: fitted(
                                text,
                                compass
                                    ? 28
                                    : left
                                    ? 34
                                    : 31,
                                const Color(0xfff2faff),
                                FontWeight.bold,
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
        },
      ),
    );
    if (compass) return rail;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          height: 24,
          child: Center(
            child: fitted(
              widget.name,
              phone ? 12 : 14,
              const Color(0xffc4d8e8),
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 142, maxHeight: 323),
              child: SizedBox.expand(child: rail),
            ),
          ),
        ),
        SizedBox(
          height: 24,
          child: Center(child: fitted(unit, phone ? 12 : 14, dim)),
        ),
      ],
    );
  }
}

class _Scale extends CustomPainter {
  _Scale(this.value, this.step, this.compass, this.left, this.phone);
  final double? value;
  final double step;
  final bool compass, left, phone;
  @override
  void paint(Canvas c, Size size) {
    final p = Paint();
    final w = size.width;
    final n = value;
    void mark(String text, double x, double y, double opacity) {
      if (opacity <= 0) return;
      final style = type(
        compass ? (phone ? 18 : 17) : (phone ? 20 : 18),
        const Color(0xffc0d7ea).withValues(alpha: math.min(1, opacity)),
        FontWeight.w500,
      );
      final label = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(c, Offset(x - label.width / 2, y - label.height / 2));
      label.dispose();
    }

    c.save();
    c.clipRect(Offset.zero & size);
    if (n != null) {
      if (compass) {
        c.drawLine(
          const Offset(5, 51),
          Offset(w - 5, 51),
          p..color = const Color(0xff637d85),
        );
      }
      final index = n / step;
      final extent = compass ? 33 : 14;
      for (int i = index.floor() - extent; i <= index.ceil() + extent; i++) {
        final d = (i - index) * (compass ? 10 : 10.4);
        final major = i % (compass ? 10 : 5) == 0;
        p.color = major ? const Color(0xffbfdfdf) : const Color(0xff7cabc9);
        if (compass) {
          final x = w / 2 + d;
          c.drawLine(
            Offset(x, 48),
            Offset(
              x,
              major
                  ? 31
                  : i % 5 == 0
                  ? 36
                  : 41,
            ),
            p,
          );
          if (major) {
            final deg = i % 360;
            mark(
              const {0: 'N', 90: 'E', 180: 'S', 270: 'W'}[deg] ??
                  '$deg'.padLeft(3, '0'),
              x,
              17,
              math.min((d.abs() - 62) / 11, (w / 2 - 15 - d.abs()) / 15),
            );
          }
        } else if (i >= 0) {
          final y = 134 - d;
          final len = major ? 20.0 : 8.0;
          c.drawLine(
            Offset(left ? 107 : 9, y),
            Offset(left ? 107 - len : 9 + len, y),
            p,
          );
          if (major) {
            mark(
              '${(i * step).round()}',
              left ? 51 : 65,
              y,
              math.min((d.abs() - 34) / 6, (124 - d.abs()) / 8),
            );
          }
        }
      }
    }
    final flag = Path();
    if (compass) {
      c.translate(w / 2, 0);
      flag
        ..moveTo(-45, 3)
        ..lineTo(45, 3)
        ..lineTo(45, 41)
        ..lineTo(10, 41)
        ..lineTo(0, 52)
        ..lineTo(-10, 41)
        ..lineTo(-45, 41);
    } else {
      if (!left) {
        c.translate(w, 0);
        c.scale(-1, 1);
      }
      flag
        ..moveTo(3, 110)
        ..lineTo(94, 110)
        ..lineTo(113, 134)
        ..lineTo(94, 158)
        ..lineTo(3, 158);
    }
    c.drawPath(flag..close(), p..color = const Color(0xff0e2b41));
    c.drawPath(
      flag,
      p
        ..color = n == null ? const Color(0xff779296) : const Color(0xff7ac6ff)
        ..style = PaintingStyle.stroke
        ..strokeWidth = compass ? 1.8 : 2,
    );
    c.restore();
  }

  @override
  bool shouldRepaint(_Scale old) =>
      old.value != value ||
      old.step != step ||
      old.phone != phone ||
      old.left != left;
}

class ShipInstrument extends StatelessWidget {
  const ShipInstrument(this.f, this.landing, {super.key});
  final Frame f;
  final bool landing;
  @override
  Widget build(BuildContext context) {
    if (!f.seated) {
      return Center(
        child: Text(f.state.isEmpty ? '等待遥测' : '未在座位', style: type(16, dim)),
      );
    }
    final s = f.state;
    final phone = MediaQuery.sizeOf(context).width <= 680;
    final faces = (s['faces'] as List?)?.whereType<Json>().toList() ?? [];
    final sink = s['sinkWarning'] == true;
    final gear = switch (s['gear']) {
      2 => '起落架放下中',
      3 => '起落架放下',
      _ => '起落架 —',
    };
    final ground = switch (s['landed']) {
      true => '已着陆',
      false => '未接地',
      _ => '接地状态 —',
    };
    return FractionallySizedBox(
      widthFactor: phone ? .985 : .94,
      heightFactor: phone ? .985 : .94,
      child: FittedBox(
        child: SizedBox(
          width: 424,
          height: 354,
          child: Stack(
            children: [
              Positioned.fill(
                child: SvgPicture.asset(
                  landing ? 'art/landing.svg' : 'art/ship.svg',
                  excludeFromSemantics: true,
                ),
              ),
              if (landing) ...[
                Positioned(
                  top: 34,
                  left: 8,
                  right: 8,
                  height: 45,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        sink ? '下降过快' : '进近辅助',
                        style: type(phone ? 26 : 24, warn),
                      ),
                      Text(
                        '   ${_signed(f.number('vertical'))}${f.number('vertical') == null ? '' : ' m/s'}',
                        style: type(phone ? 26 : 24, warn),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 279,
                  left: 12,
                  right: 12,
                  height: 35,
                  child: Center(
                    child: fitted('$gear　·　$ground', phone ? 23 : 18),
                  ),
                ),
              ] else ...[
                Positioned.fill(child: CustomPaint(painter: _Shields(faces))),
                for (final face in faces) _face(face, phone),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _face(Json face, bool phone) {
    final name = face['name'];
    final side = name == '左' || name == '右';
    final low = face['low'] == true;
    final pair = [
      Text(
        '${low ? '! ' : ''}$name',
        style: type(
          phone ? 22 : 17,
          low ? danger : const Color(0xffc9dcdb),
        ).copyWith(shadows: shadows),
      ),
      Text(
        reading(face['value'], unit: '%'),
        style: type(
          phone ? 25 : 22,
          low ? danger : const Color(0xfffcfaf1),
          FontWeight.w500,
        ).copyWith(shadows: shadows),
      ),
    ];
    if (side) {
      return Positioned(
        top: 145,
        left: name == '左' ? 2 : 348,
        width: 74,
        height: 65,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(children: pair),
        ),
      );
    }
    return Positioned(
      top: name == '后' ? 318 : 4,
      left: 92,
      right: 92,
      height: 32,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          children: [pair.first, const SizedBox(width: 16), pair.last],
        ),
      ),
    );
  }
}

class _Shields extends CustomPainter {
  _Shields(this.faces);
  final List<Json> faces;
  @override
  void paint(Canvas c, Size size) {
    const pi = math.pi;
    final circle = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: 131.5,
    );
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final sweep = switch (faces.length) {
      1 => pi * 2,
      2 => pi - .2,
      _ => 1.366,
    };
    for (final face in faces) {
      final angle = switch (face['name']) {
        '左' => pi,
        '右' => 0.0,
        '后' => pi / 2,
        _ => -pi / 2,
      };
      final start = faces.length == 1 ? -pi / 2 : angle - sweep / 2;
      c.drawArc(
        circle,
        start,
        sweep,
        false,
        p..color = const Color(0xff355057),
      );
      final v = face['value'];
      if (v is num && v > 0) {
        c.drawArc(
          circle,
          start,
          sweep * v.clamp(0, 100) / 100,
          false,
          p..color = face['low'] == true ? danger : const Color(0xff5bacf5),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Shields old) => old.faces != faces;
}

class _Planet extends StatelessWidget {
  const _Planet(this.f, this.open);
  final Frame f;
  final VoidCallback? open;
  @override
  Widget build(BuildContext context) {
    final align = f.mode == 'align';
    final phone = MediaQuery.sizeOf(context).width <= 680;
    final path = f.state['path'] as List?;
    final eta = f.number('eta'),
        distance = f.number('remaining'),
        time = f.number('time');
    final target = f.progress('calibration'), drive = f.progress('spool');
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        glyph('quantum', 27),
        const SizedBox(width: 8),
        Text(
          align ? '量子对准' : '量子航行',
          style: type(phone ? 17 : 21).copyWith(letterSpacing: 1.5),
        ),
        if (open != null) Text('   ›', style: type(23)),
      ],
    );
    return Column(
      children: [
        SizedBox(
          height: 44,
          child: open == null
              ? Center(
                  child: FittedBox(fit: BoxFit.scaleDown, child: title),
                )
              : TextButton(
                  onPressed: open,
                  child: FittedBox(fit: BoxFit.scaleDown, child: title),
                ),
        ),
        SizedBox(height: phone ? 2 : 7),
        fitted(
          '${path == null || path.isEmpty ? '—' : path.last}　→　${f.state['destination'] ?? '—'}',
          phone ? 12 : 14,
          const Color(0xffc3d6d8),
        ),
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Transform.scale(
                    scale: align ? .955 : .93,
                    child: const Image(
                      image: AssetImage('art/planet.webp'),
                      excludeFromSemantics: true,
                    ),
                  ),
                  if (align)
                    FittedBox(
                      child: SizedBox.square(
                        dimension: 360,
                        child: CustomPaint(
                          painter: _Dial(target, drive),
                          child: Stack(
                            children: [
                              for (final (x, icon, label, v, color) in [
                                (
                                  103.0,
                                  'target',
                                  '目标校准',
                                  target,
                                  const Color(0xff93d2ff),
                                ),
                                (
                                  257.0,
                                  'drive',
                                  '引擎启动',
                                  drive,
                                  const Color(0xffffc596),
                                ),
                              ])
                                Positioned(
                                  left: x - 69,
                                  top: 115,
                                  width: 138,
                                  child: Column(
                                    children: [
                                      glyph(icon, 28, color),
                                      const SizedBox(height: 7),
                                      Text(label, style: type(19, color)),
                                      const SizedBox(height: 8),
                                      Text.rich(
                                        TextSpan(
                                          text: reading(v?.floor()),
                                          style: type(
                                            43,
                                            const Color(0xfffffbf2),
                                            FontWeight.bold,
                                          ),
                                          children: [
                                            if (v != null)
                                              TextSpan(
                                                text: '%',
                                                style: type(21),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment(0, .35),
                          colors: [Color(0xcf07131c), Colors.transparent],
                        ),
                      ),
                      child: Center(
                        child: FractionallySizedBox(
                          widthFactor: .72,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(height: 30),
                              Text(
                                '距抵达',
                                style: type(16).copyWith(letterSpacing: 3),
                              ),
                              fitted(clock(eta), 64, ink, FontWeight.w500),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (!align)
          _Minor([
            (
              'distance',
              '剩余距离',
              distance == null ? '—' : grouped(reading(distance / 1000)),
              'km',
            ),
            ('clock', '本地抵达', _arrival(time, eta), ''),
          ]),
        SizedBox(
          height: 40,
          child: Center(
            child: fitted(
              align
                  ? f.alignmentNote
                  : f.state['trip'] == null
                  ? '航段消耗估算　—'
                  : '航段消耗估算　${reading(f.state['trip'], digits: 1)} 个百分点',
              14,
              align ? ink : dim,
            ),
          ),
        ),
      ],
    );
  }

  String _arrival(double? time, double? eta) {
    if (time == null || eta == null || eta < 0) return '—';
    final ms = time + eta * 1000;
    if (ms.abs() > 8640000000000000) return '—';
    final at = DateTime.fromMillisecondsSinceEpoch(ms.round());
    return [
      at.hour,
      at.minute,
      at.second,
    ].map((v) => v.toString().padLeft(2, '0')).join(':');
  }
}

class _Dial extends CustomPainter {
  _Dial(this.target, this.drive);
  final double? target, drive;
  @override
  void paint(Canvas c, Size s) {
    const center = Offset(180, 180);
    final circle = Rect.fromCircle(center: center, radius: 164);
    final p = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xf507151b), Color(0xbd07151b), Color(0x11061217)],
        stops: [0, .64, 1],
      ).createShader(circle);
    c.drawCircle(center, 155, p);
    p.shader = null;
    c.drawLine(
      const Offset(180, 142),
      const Offset(180, 230),
      p..color = const Color(0xff41555b),
    );
    for (final (amount, direction, color, tip) in [
      (target, 1, blue, const Color(0xff93d2ff)),
      (drive, -1, copper, const Color(0xffffc596)),
    ]) {
      const start = math.pi / 2;
      c.drawArc(
        circle,
        start,
        direction * math.pi,
        false,
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9
          ..color = amount == null
              ? const Color(0x57374f56)
              : const Color(0xff374f56),
      );
      if (amount == null || amount == 0) continue;
      final length = direction * math.pi * amount / 100;
      c.drawArc(circle, start, length, false, p..color = color);
      if (amount >= 99) continue;
      final point = center + Offset.fromDirection(start + length, 164);
      c.drawCircle(
        point,
        6.5,
        p
          ..style = PaintingStyle.fill
          ..color = night,
      );
      c.drawCircle(point, 5, p..color = tip);
    }
    for (final y in [9.0, 337.0]) {
      c.drawRect(
        Rect.fromLTWH(178.5, y, 3, 14),
        p
          ..style = PaintingStyle.fill
          ..color = night,
      );
    }
  }

  @override
  bool shouldRepaint(_Dial old) => old.target != target || old.drive != drive;
}
