import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'model.dart';

const night = Color(0xff09151d),
    ink = Color(0xffeff8ff),
    dim = Color(0xffb1c9da),
    ice = Color(0xff8acbff),
    blue = Color(0xff429bea),
    copper = Color(0xffdf7942),
    danger = Color(0xffff948b),
    good = Color(0xff87e4ca);
const timing = Cubic(.22, 1, .36, 1);
TextStyle type(double size, [Color color = ink]) => TextStyle(
  fontSize: size,
  color: color,
  fontWeight: FontWeight.w600,
  fontFeatures: const [FontFeature.tabularFigures()],
);
Widget glyph(String name, [double width = 20, Color color = ice]) =>
    SvgPicture.asset(
      'assets/$name.svg',
      width: width,
      height: width,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      excludeFromSemantics: true,
    );
Widget fitted(String text, double size, [Color color = ink]) => FittedBox(
  fit: BoxFit.scaleDown,
  child: Text(text, style: type(size, color)),
);

class Sky extends StatelessWidget {
  const Sky({super.key});
  @override
  Widget build(BuildContext context) => const Positioned.fill(
    child: IgnorePointer(
      child: RepaintBoundary(child: CustomPaint(painter: _Horizon())),
    ),
  );
}

class _Horizon extends CustomPainter {
  const _Horizon();
  @override
  void paint(Canvas c, Size s) {
    final center = Offset(s.width * .5, s.height * .62);
    final rect = Offset.zero & s;
    c.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, .16),
          radius: .75,
          colors: [Color(0xff1c3f50), night, Color(0xff060f17)],
        ).createShader(rect),
    );
    final random = math.Random(54);
    for (int i = 0; i < 360; i++) {
      c.drawCircle(
        Offset(random.nextDouble() * s.width, random.nextDouble() * s.height),
        random.nextDouble() * .85,
        Paint()..color = ice.withValues(alpha: .13 + random.nextDouble() * .34),
      );
    }
    final r = s.width * 1.68;
    final horizon = Rect.fromCircle(center: center.translate(0, r), radius: r);
    c.drawCircle(
      horizon.center,
      r,
      Paint()
        ..color = const Color(0xff65a5bc)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 21),
    );
    c.drawCircle(
      horizon.center,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            night,
            Color(0xff091724),
            Color(0xff193141),
            Color(0xff497287),
            Color(0xffc2e1e8),
          ],
          stops: [0, .94, .99, .999, 1],
        ).createShader(horizon),
    );
    c.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.transparent, night],
          stops: [0, .49, .89],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_Horizon old) => false;
}

/// Only interpolate the three moving tapes. All other values and alerts use the
/// live snapshot. Key changes dispose the previous interpolator immediately.
class FlightInstrument extends StatelessWidget {
  const FlightInstrument(
    this.f, {
    super.key,
    required this.motion,
    required this.remote,
  });
  final Frame f;
  final bool motion, remote;
  @override
  Widget build(BuildContext context) {
    final heading = f.number('heading');
    final near = f.mode == 'approach';
    final identity = (
      f.state['key'],
      f.state['ship'],
      f.state['seat'],
      f.state['role'],
      f.mode,
    );
    final animate = motion && f.state['key'] != null && f.alarms.isEmpty;
    return LayoutBuilder(
      builder: (context, c) {
        final width = c.maxWidth;
        final h = (width * .52).clamp(220.0, 392.0);
        final side = (width * .18).clamp(60.0, 132.0);
        Widget tape(String name, double? value, double step) => _Tape(
          key: ValueKey((identity, name, value == null, animate)),
          value: value,
          name: name,
          step: step,
          ms: animate ? (remote ? 130 : 65) : 0,
        );
        return Column(
          children: [
            SizedBox(
              width: math.min(640, width),
              height: 62,
              child: tape('航向', heading, 1),
            ),
            SizedBox(
              height: h,
              child: Row(
                children: [
                  SizedBox(
                    width: side,
                    child: tape('速度', f.number('speed'), near ? 2 : 10),
                  ),
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(f.mode),
                      duration: Duration(milliseconds: animate ? 285 : 0),
                      curve: timing,
                      tween: Tween(begin: .98, end: 1),
                      builder: (_, v, child) =>
                          Transform.scale(scale: v, child: child),
                      child: _Core(f),
                    ),
                  ),
                  SizedBox(
                    width: side,
                    child: tape('雷达高度', f.number('radar'), near ? 2 : 20),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (final (label, key, unit, digits) in [
                  ('垂直速度', 'vertical', 'm/s', 1),
                  ('海拔', 'altitude', 'm', 0),
                  ('过载', 'g', 'G', 1),
                ])
                  Expanded(
                    child: Column(
                      children: [
                        Text(label, style: type(13, dim)),
                        fitted(
                          reading(
                            f.number(key),
                            digits: digits,
                            unit: ' $unit',
                          ),
                          width > 550 ? 25 : 17,
                          key == 'vertical' && f.state['sinkWarning'] == true
                              ? danger
                              : ink,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 20,
              runSpacing: 6,
              children: [
                for (final (k, label, unit) in [
                  ('hull', '舰体', '%'),
                  ('shield', '总盾', '%'),
                  ('decoy', '诱饵弹', ''),
                  ('noise', '噪声场', ''),
                ])
                  Text(
                    '$label  ${reading(f.number(k), unit: unit)}',
                    style: type(13, dim),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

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
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: anim,
      builder: (_, child) {
        final n = value(widget), left = widget.name == '速度';
        final text = compass && n != null
            ? '${(n.round() % 360).toString().padLeft(3, '0')}°'
            : reading(n);
        final unit = compass
            ? ''
            : left
            ? 'm/s'
            : 'm';
        return Semantics(
          label: widget.name,
          value: '$text $unit',
          excludeSemantics: true,
          child: CustomPaint(
            painter: _Scale(n, widget.step, compass, left),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (!compass) ...[
                  Align(
                    alignment: Alignment.topCenter,
                    child: fitted(widget.name, 14, dim),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Text(unit, style: type(13, dim)),
                  ),
                ],
                SizedBox(
                  width: compass ? 76 : null,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: compass ? 0 : 11),
                    child: fitted(text, compass ? 24 : 32),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _Scale extends CustomPainter {
  _Scale(this.n, this.step, this.horizontal, this.left);
  final double? n;
  final double step;
  final bool horizontal, left;
  @override
  void paint(Canvas c, Size size) {
    final w = size.width, h = size.height, x = w / 2, y = h / 2;
    final p = Paint()
      ..color = dim
      ..strokeWidth = 1;
    void label(String text, double dx, double dy) {
      final writer = TextPainter(
        text: TextSpan(
          text: text,
          style: type(w < 100 ? 11 : 14, dim).copyWith(fontFamily: 'Vega'),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (writer.width <= w - 24) {
        writer.paint(c, Offset(dx - writer.width / 2, dy - writer.height / 2));
      }
    }

    final number = n;
    if (number != null) {
      final offset = number / step;
      for (int i = offset.floor() - 36; i <= offset.ceil() + 36; i++) {
        final distance = (i - offset) * 11;
        if (horizontal) {
          final at = x + distance;
          if (at < 1 || at > w - 1 || distance.abs() < 48) continue;
          c.drawLine(
            Offset(at, 54),
            Offset(
              at,
              i % 10 == 0
                  ? 36
                  : i % 5 == 0
                  ? 42
                  : 48,
            ),
            p,
          );
          final deg = i % 360;
          if (i % 10 == 0 && at > 18 && at < w - 18 && distance.abs() > 63) {
            label(
              const {0: 'N', 90: 'E', 180: 'S', 270: 'W'}[deg] ?? '$deg',
              at,
              22,
            );
          }
        } else {
          final at = y - distance;
          if (at < 31 || at > h - 30 || distance.abs() < 28) continue;
          final len = i % 5 == 0 ? 19.0 : 8.0;
          c.drawLine(
            Offset(left ? w - 4 : 4, at),
            Offset(left ? w - 4 - len : 4 + len, at),
            p,
          );
          if (i % 5 == 0 && distance.abs() > 34) {
            label('${(i * step).round()}', x + (left ? -10 : 10), at);
          }
        }
      }
    }
    final path = Path();
    if (horizontal) {
      path.moveTo(x - 44, 10);
      path.lineTo(x + 44, 10);
      path.lineTo(x + 44, 51);
      path.lineTo(x + 9, 51);
      path.lineTo(x, 60);
      path.lineTo(x - 9, 51);
      path.lineTo(x - 44, 51);
    } else {
      if (!left) {
        c.translate(w, 0);
        c.scale(-1, 1);
      }
      path.moveTo(2, y - 23);
      path.lineTo(w - 15, y - 23);
      path.lineTo(w - 2, y);
      path.lineTo(w - 15, y + 23);
      path.lineTo(2, y + 23);
    }
    path.close();
    c.drawPath(path, Paint()..color = const Color(0xff112e43));
    c.drawPath(
      path,
      p
        ..color = ice
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_Scale old) => old.n != n || old.step != step;
}

class _Core extends StatelessWidget {
  const _Core(this.f);
  final Frame f;
  @override
  Widget build(BuildContext context) {
    final data = f.state;
    final faces = [
      if (f.seated) ...?(data['faces'] as List?)?.whereType<Json>(),
    ];
    final target = f.number('calibration'), drive = f.number('spool');
    return Center(
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _Dial(f.mode, faces, target, drive),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (f.mode == 'align') ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      for (final (label, value, icon) in [
                        ('目标校准', target, 'target'),
                        ('引擎启动', drive, 'drive'),
                      ])
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              glyph(icon, 23),
                              fitted(label, 14, dim),
                              fitted(reading(value, unit: '%'), 23),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (target == 100 && drive == 100)
                  const Align(
                    alignment: Alignment(0, .65),
                    child: Text('两项已就绪'),
                  ),
              ] else if (f.mode == 'travel')
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      glyph('quantum', 24),
                      fitted(data['destination'] ?? '量子航行', 17),
                      fitted(clock(f.number('eta')), 33),
                      fitted(
                        reading(f.number('remaining'), unit: ' m'),
                        16,
                        dim,
                      ),
                    ],
                  ),
                )
              else if (f.mode == 'approach')
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.flight_land, color: ice),
                    Text('进近辅助', style: type(15)),
                    fitted(
                      reading(f.number('vertical'), digits: 1, unit: ' m/s'),
                      30,
                    ),
                    Text(
                      data['landed'] == true
                          ? '已着陆'
                          : data['sinkWarning'] == true
                          ? '下降过快'
                          : '起落架放下中 / 已放下',
                      style: type(
                        12,
                        data['sinkWarning'] == true ? danger : dim,
                      ),
                    ),
                  ],
                )
              else if (!f.seated)
                Text(f.state.isEmpty ? '等待遥测' : '未在座位', style: type(16, dim))
              else
                for (final face in faces)
                  Align(
                    alignment: switch (face['name']) {
                      '左' => Alignment.centerLeft,
                      '右' => Alignment.centerRight,
                      '后' => Alignment.bottomCenter,
                      _ => Alignment.topCenter,
                    },
                    child: FractionallySizedBox(
                      widthFactor: ['左', '右'].contains(face['name'])
                          ? 0.145
                          : 0.45,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${face['name']}${['左', '右'].contains(face['name']) ? '\n' : ' '}${reading(face['value'], unit: '%')}',
                          textAlign: TextAlign.center,
                          style: type(16, face['low'] == true ? danger : ink),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dial extends CustomPainter {
  _Dial(this.mode, this.faces, this.target, this.drive);
  final String mode;
  final List<Json> faces;
  final double? target, drive;
  @override
  void paint(Canvas c, Size s) {
    const pi = math.pi;
    c.translate(s.width / 2, s.height / 2);
    c.scale(s.width / 360);
    void arc(double start, double sweep, double? value, Color color, double r) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 7
        ..color = const Color(0xff314856);
      final rect = Rect.fromCircle(center: Offset.zero, radius: r);
      c.drawArc(rect, start, sweep, false, p);
      if (value != null && value > 0) {
        c.drawArc(
          rect,
          start,
          sweep * value.clamp(0, 100) / 100,
          false,
          p..color = color,
        );
      }
    }

    if (mode == 'align') {
      arc(pi / 2 + .025, pi - .05, target, blue, 164);
      arc(pi / 2 - .025, -pi + .05, drive, copper, 164);
      return;
    }
    if (mode != 'flight') return;
    for (final face in faces) {
      final center = switch (face['name']) {
        '左' => pi,
        '右' => 0.0,
        '后' => pi / 2,
        _ => -pi / 2,
      };
      final sweep = 2 * pi / faces.length - .14;
      arc(
        center - sweep / 2,
        sweep,
        (face['value'] as num?)?.toDouble(),
        face['low'] == true ? danger : blue,
        121,
      );
    }
    // Original faceted silhouette, deliberately not a model identification.
    for (final side in [-1.0, 1.0]) {
      c.save();
      c.scale(side, 1);
      void facet(int color, List<double> xy) {
        final p = Path()..moveTo(xy[0], xy[1]);
        for (var i = 2; i < xy.length; i += 2) {
          p.lineTo(xy[i], xy[i + 1]);
        }
        c.drawPath(p..close(), Paint()..color = Color(color));
      }

      facet(0xff7393a6, [
        0,
        -99,
        15,
        -43,
        32,
        -56,
        38,
        -16,
        86,
        25,
        99,
        65,
        35,
        49,
        0,
        88,
      ]);
      facet(0xffc4dce2, [0, -99, 17, -31, 31, -53, 28, 44, 0, 88]);
      facet(0xff24455c, [0, -65, 12, -20, 0, 0]);
      facet(0xff365b6e, [19, -15, 34, 7, 30, 62, 19, 44]);
      facet(0xffd8eef3, [38, -16, 86, 25, 59, 16, 37, 33]);
      facet(0xff183044, [38, 35, 86, 25, 99, 65, 46, 47]);
      facet(0xffda874a, [3, 14, 13, 6, 6, 29]);
      facet(0xff84deed, [20, 60, 32, 66, 28, 89]);
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_Dial old) =>
      old.mode != mode ||
      old.faces != faces ||
      old.target != target ||
      old.drive != drive;
}
