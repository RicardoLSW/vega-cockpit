import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

// KKPA-585 · 天际 R5. The original illustration is separate from live marks.
const night = Color(0xff060d13),
    ink = Color(0xfff1f7fe),
    dim = Color(0xffaec2d4),
    ice = Color(0xff85caff),
    blue = Color(0xff429bea),
    copper = Color(0xffdf7942),
    danger = Color(0xffff9684),
    good = Color(0xff6be8be),
    warn = Color(0xffffbf77),
    track = Color(0xff2b465e),
    pale = Color(0xffb7ddff);
// Inconsolata covers the half-cell symbols (°, −, —, ✓) that are
// proportional even in Noto Sans Mono CJK. Han glyphs use two cells.
const _font = 'VegaMono';
const _fallback = ['VegaMonoCJK'];
const timing = Cubic(.22, 1, .36, 1);
const shadows = [
  Shadow(color: Color(0xff061319), blurRadius: 5, offset: Offset(0, 1)),
  Shadow(color: Color(0xaa061319), blurRadius: 12),
];
TextStyle type(
  double size, [
  Color color = ink,
  FontWeight weight = FontWeight.w600,
]) => TextStyle(
  fontFamily: _font,
  fontFamilyFallback: _fallback,
  height: 1.22,
  fontSize: size,
  color: color,
  fontWeight: weight,
);
Widget fitted(
  String text,
  double size, [
  Color color = ink,
  FontWeight weight = FontWeight.w600,
]) => FittedBox(
  fit: BoxFit.scaleDown,
  child: Text(text, style: type(size, color, weight), maxLines: 1),
);
const _lineArt = {
  'link',
  'pin',
  'deck',
  'perf',
  'log',
  'boost',
  'emit',
  'cool',
  'distance',
  'clock',
  'pulse',
  'credit',
  'altitude',
  'vertical',
  'settings',
  'pad',
  'warn',
};
Widget glyph(String name, [double width = 20, Color color = ice]) =>
    SvgPicture.asset(
      '${_lineArt.contains(name) ? 'art' : 'assets'}/$name.svg',
      width: width,
      height: width,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      excludeFromSemantics: true,
    );
Widget logo() => SvgPicture.string(
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 46 34"><path d="M0 2h12l12 20L36 2h10L24 34Z" fill="#85caff"/><path d="M16 2h15l-7 13Z" fill="#447991"/></svg>',
  width: 37,
  height: 27,
  excludeFromSemantics: true,
);

String grouped(String raw) =>
    raw.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

ThemeData cockpitTheme() => ThemeData(
  brightness: Brightness.dark,
  fontFamily: _font,
  fontFamilyFallback: _fallback,
  scaffoldBackgroundColor: night,
  colorScheme: const ColorScheme.dark(
    primary: ice,
    onPrimary: night,
    surface: Color(0xff102027),
    onSurface: ink,
    error: danger,
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      foregroundColor: ink,
      padding: EdgeInsets.zero,
      minimumSize: const Size(44, 44),
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: const Color(0xff0b1821),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide.none,
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: const BorderSide(color: ice, width: 2),
    ),
  ),
  materialTapTargetSize: MaterialTapTargetSize.padded,
);

class Sky extends StatelessWidget {
  const Sky({
    super.key,
    this.active = false,
    this.moving = false,
    this.warp = false,
  });
  final bool active, moving, warp;
  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (_, c) {
            final height = !active
                ? c.maxHeight
                : c.maxWidth <= 680
                ? 625.0
                : c.maxWidth < 1020
                ? c.maxHeight * .63
                : c.maxHeight;
            const image = Image(
              image: AssetImage('art/horizon.webp'),
              fit: BoxFit.fill,
              excludeFromSemantics: true,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: height,
                  child: !active
                      ? const Opacity(opacity: .25, child: image)
                      : height < c.maxHeight
                      ? ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (r) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black,
                              Colors.black,
                              Colors.transparent,
                            ],
                            stops: [0, .70, 1],
                          ).createShader(r),
                          child: image,
                        )
                      : image,
                ),
                if (moving &&
                    TickerMode.valuesOf(context).enabled &&
                    !MediaQuery.disableAnimationsOf(context))
                  _Drift(warp),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// A small, independent foreground layer; no telemetry, app rebuild or frame
/// acquisition on a background tick. Removed entirely on loss, alarm or hide.
class _Drift extends StatefulWidget {
  const _Drift(this.warp);
  final bool warp;
  @override
  State<_Drift> createState() => _DriftState();
}

class _DriftState extends State<_Drift> {
  final time = ValueNotifier<double>(0);
  late final Timer timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(
      const Duration(milliseconds: 42),
      (t) => time.value = t.tick * .042,
    );
  }

  @override
  void dispose() {
    timer.cancel();
    time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(painter: _Stars(time, widget.warp)));
}

class _Stars extends CustomPainter {
  _Stars(this.time, this.warp) : super(repaint: time);
  final ValueNotifier<double> time;
  final bool warp;
  static final _random = math.Random(841);
  static final stars = List.generate(
    185,
    (_) => (
      _random.nextDouble(),
      _random.nextDouble(),
      _random.nextDouble(),
      _random.nextDouble(),
    ),
  );
  @override
  void paint(Canvas c, Size size) {
    final t = time.value, w = size.width, h = size.height;
    final center = Offset(
      w * .5,
      h *
          (w <= 680
              ? .34
              : w < 1020
              ? .28
              : .42),
    );
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final (a, b, d, p) in stars.take((w * h / 5300).round() + 48)) {
      final z = (a + t * (.1 + d * .07)) % 1;
      final dir = Offset.fromDirection(b * math.pi * 2);
      final pos = warp
          ? center + dir * ((.08 + .95 * z * z) * size.longestSide * .72)
          : Offset(
              ((a + t * (.0012 + .0045 * p)) % 1) * w,
              (.08 + b * .70) * h + math.sin(d * 6 + t * .21) * 3,
            );
      final fade = warp
          ? math.min(1.0, math.min(z * 3, (1 - z) * 6))
          : math.min(1.0, math.min(pos.dx, w - pos.dx) / 64);
      paint.color = const Color(0xffdaf8f1).withValues(
        alpha:
            (.28 + .36 * p) *
            (.75 + .25 * math.sin(d * 6 + t * (.55 + a))) *
            fade,
      );
      if (warp) {
        c.drawLine(
          pos,
          pos - dir * ((1 + d * 4) * z * z * 4),
          paint..strokeWidth = .6 + d,
        );
      } else {
        c.drawCircle(pos, .45 + p * p * p, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Stars old) => old.warp != warp;
}
