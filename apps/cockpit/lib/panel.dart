import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'deck.dart';
import 'instruments.dart';
import 'model.dart';
import 'skyline.dart';
import 'status_strip.dart';
import 'wings.dart';

const _icons = [
  'flight',
  'combat',
  'power',
  'quantum',
  'navigate',
  'health',
  'deck',
  'perf',
  'log',
];
const _titles = [
  '综合驾驶舱',
  '战斗防御',
  '舰船工程',
  '量子航行',
  '任务导航',
  '生命维持',
  '操控台',
  '性能监控',
  '航行日志',
];

bool _typing() {
  final focus = FocusManager.instance.primaryFocus;
  return focus?.context?.findAncestorStateOfType<EditableTextState>() != null ||
      focus?.context?.widget is EditableText;
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.model,
    required this.remote,
    required this.onSettings,
    this.banner,
    this.window,
    this.deckStore,
  });
  final ScreenModel model;
  final bool remote;
  final VoidCallback onSettings;
  final Widget? banner;
  final WindowActions? window;
  final DeckOrderStore? deckStore;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: CallbackShortcuts(
      bindings: {
        for (int i = 0; i < 9; i++)
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
          ): () {
            if (!_typing()) model.select(stations.keys.elementAt(i));
          },
        const SingleActivator(LogicalKeyboardKey.digit0): () {
          if (!_typing()) model.select(null);
        },
      },
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          listenable: model,
          builder: (context, _) {
            final frame = model.frame;
            final motion =
                model.motion && !MediaQuery.disableAnimationsOf(context);
            final alarm = frame.alarms.isNotEmpty;
            final id = model.station;
            final bright = id == 'flight' || id == 'quantum';
            return Stack(
              children: [
                Sky(
                  active: bright,
                  moving:
                      bright &&
                      motion &&
                      model.ambient &&
                      !alarm &&
                      frame.state.isNotEmpty,
                  warp: frame.mode == 'travel',
                ),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (_, box) {
                      final w = box.maxWidth;
                      final pad = w <= 370
                          ? 10.0
                          : w <= 680
                          ? 14.0
                          : w < 1020
                          ? 22.0
                          : w < 1200
                          ? 18.0
                          : (w * .03).clamp(20.0, 64.0);
                      return Column(
                        children: [
                          ?banner,
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: pad),
                            child: _Header(model, onSettings, window),
                          ),
                          if (alarm)
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: pad),
                              child: _Alarm(model),
                            ),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: pad),
                              child: LayoutBuilder(
                                builder: (_, constraints) {
                                  final content = TweenAnimationBuilder<double>(
                                    duration: Duration(
                                      milliseconds: motion && !alarm ? 245 : 0,
                                    ),
                                    curve: timing,
                                    tween: Tween(begin: 0, end: 1),
                                    builder: (_, v, child) =>
                                        Transform.translate(
                                          offset: Offset(
                                            id == 'deck' ? 0 : (1 - v) * 14,
                                            0,
                                          ),
                                          child: child,
                                        ),
                                    child: _Station(
                                      model,
                                      remote,
                                      motion,
                                      constraints.maxHeight,
                                      deckStore,
                                    ),
                                  );
                                  // 07 owns its scroll view so the phone receipt stays
                                  // outside it, directly above the shared navigation.
                                  if (id == 'deck') return content;
                                  return SingleChildScrollView(
                                    key: ValueKey(id),
                                    child: content,
                                  );
                                },
                              ),
                            ),
                          ),
                          _Navigation(model, onSettings, pad),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header(this.model, this.settings, this.window);
  final ScreenModel model;
  final VoidCallback settings;
  final WindowActions? window;
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context), w = size.width;
    final phone = w <= 680;
    final frame = model.frame;
    final s = frame.state;
    final active = s.isNotEmpty;
    final seat =
        frame.unavailable?.reason ??
        (s['pilot'] == true
            ? '驾驶席'
            : s['turret'] == true
            ? '炮塔'
            : frame.seated
            ? '在座'
            : s['game'] == 1
            ? '主菜单'
            : s['movement'] == null
            ? '—'
            : '离座');
    final n = stations.keys.toList().indexOf(model.station);
    final fixed = model.pinned != null;
    final gap = phone
        ? 4.0
        : w >= 1200
        ? w * .0145
        : 8.0;
    final caption = Row(
      spacing: gap,
      children: [
        if (!phone)
          Row(
            spacing: w >= 1200 ? 11 : 5,
            children: [
              logo(),
              Text(
                'VEGA',
                style: type(
                  19,
                  ink,
                  FontWeight.bold,
                ).copyWith(fontStyle: FontStyle.italic, letterSpacing: 3.2),
              ),
            ],
          ),
        Text(
          '0${n + 1} ${phone ? '' : '/ '}${_titles[n]}',
          style: type(phone ? 15 : 17).copyWith(letterSpacing: .7),
        ),
        if (w >= 816 && active) ...[
          Tooltip(
            message: '本屏收到的不同时间样本数',
            child: Text(
              '#${model.samples}',
              style: type(13, dim).copyWith(letterSpacing: 1.1),
            ),
          ),
          Text(seat, style: type(14, dim)),
          if (w >= 1200 && frame.seated && frame.unavailable == null)
            Flexible(
              child: Text(
                [s['ship'], s['mode']].whereType<String>().join('　'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(13, dim),
              ),
            ),
        ],
      ],
    );
    final button = TextButton.styleFrom(
      padding: EdgeInsets.symmetric(horizontal: phone ? 7 : 16),
      minimumSize: const Size(44, 44),
    );
    return SizedBox(
      height: frame.alarms.isNotEmpty
          ? 50
          : phone
          ? 54
          : w >= 1020 && size.height <= 850
          ? 56
          : 68,
      child: Row(
        spacing: gap,
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: window == null ? null : (_) => window!.drag(),
              child: phone
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(fit: BoxFit.scaleDown, child: caption),
                    )
                  : caption,
            ),
          ),
          TextButton(
            onPressed: () => model.select(fixed ? null : model.station),
            style: button.copyWith(
              backgroundColor: WidgetStatePropertyAll(
                fixed ? const Color(0xff143451) : null,
              ),
            ),
            child: Row(
              spacing: 6,
              children: [
                if (w >= 370)
                  glyph(fixed ? 'pin' : 'navigate', 18, fixed ? ice : ink),
                Text(
                  fixed ? '已固定' : '跟随',
                  style: type(phone ? 13 : 14, fixed ? ice : ink),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: settings,
            style: button,
            child: Row(
              spacing: 7,
              children: [
                if (w >= 370)
                  glyph(active ? 'link' : 'lock', 18, active ? good : warn),
                Text(
                  active ? '已连接' : '未就绪',
                  style: type(phone ? 13 : 14, active ? good : warn),
                ),
                if (!phone)
                  ExcludeSemantics(child: Text('　›', style: type(14, good))),
              ],
            ),
          ),
          if (window != null) WindowButtons(window!),
        ],
      ),
    );
  }
}

class WindowButtons extends StatelessWidget {
  const WindowButtons(this.actions, {super.key});
  final WindowActions actions;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: '最小化',
        onPressed: actions.minimize,
        icon: const Icon(Icons.remove),
      ),
      IconButton(
        tooltip: '关闭至托盘',
        onPressed: actions.close,
        icon: const Icon(Icons.close, size: 19),
      ),
    ],
  );
}

class _Alarm extends StatelessWidget {
  const _Alarm(this.model);
  final ScreenModel model;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Material(
      color: const Color(0xff49292a),
      borderRadius: BorderRadius.circular(26),
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 6),
        child: Row(
          spacing: 10,
          children: [
            glyph('warn', 19, const Color(0xffffd4bf)),
            Expanded(
              child: Text(
                model.frame.alarmText,
                maxLines: MediaQuery.sizeOf(context).width <= 680 ? 3 : 2,
                overflow: TextOverflow.ellipsis,
                style: type(15, const Color(0xffffd4bf)),
              ),
            ),
            TextButton(
              onPressed: () => model.select(model.frame.view),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xff603839),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                foregroundColor: const Color(0xffffd4bf),
              ),
              child: const Text('查看 ›'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Navigation extends StatelessWidget {
  const _Navigation(this.model, this.settings, this.pad);
  final ScreenModel model;
  final VoidCallback settings;
  final double pad;
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context), w = size.width;
    final phone = w <= 680, tablet = w > 680 && w < 1020;
    final compact = w >= 1020 && size.height < 850;
    final columns = phone ? (w >= 600 && size.height <= 520 ? 10 : 5) : 9;
    return Material(
      color: const Color(0xf507111b),
      child: Padding(
        padding: phone
            ? const EdgeInsets.symmetric(vertical: 2, horizontal: 5)
            : tablet
            ? const EdgeInsets.fromLTRB(8, 4, 8, 7)
            : EdgeInsets.fromLTRB(pad, compact ? 4 : 8, pad, compact ? 5 : 12),
        child: LayoutBuilder(
          builder: (_, c) {
            final gap = phone ? 0.0 : 5.0;
            final width = (c.maxWidth - (columns - 1) * gap) / columns - .01;
            return Wrap(
              spacing: gap,
              children: [
                for (final (i, item) in [
                  ...stations.entries,
                  if (phone) const MapEntry('settings', '设置'),
                ].indexed)
                  SizedBox(
                    width: width,
                    height: phone
                        ? 48
                        : compact
                        ? 55
                        : 57,
                    child: Builder(
                      builder: (_) {
                        final active = item.key == model.station;
                        final color = active ? const Color(0xff98d3ff) : dim;
                        final label = Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: phone ? 2 : 5,
                          children: [
                            if (i < 9)
                              Text(
                                '0${i + 1}',
                                style: type(
                                  phone ? 10 : 11,
                                  color,
                                  FontWeight.w400,
                                ),
                              ),
                            Text(
                              item.value,
                              style: type(phone ? 12 : 15, color),
                            ),
                          ],
                        );
                        return Semantics(
                          selected: active,
                          child: TextButton(
                            onPressed: () =>
                                i == 9 ? settings() : model.select(item.key),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.symmetric(
                                horizontal: phone ? 0 : 3,
                              ),
                              backgroundColor: active
                                  ? const Color(0xff143451)
                                  : null,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  phone
                                      ? 18
                                      : tablet
                                      ? 22
                                      : 30,
                                ),
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Flex(
                                direction: tablet
                                    ? Axis.vertical
                                    : Axis.horizontal,
                                mainAxisSize: MainAxisSize.min,
                                spacing: tablet
                                    ? 5
                                    : w < 1200
                                    ? 5
                                    : 9,
                                children: [
                                  if (!phone)
                                    glyph(
                                      _icons[i],
                                      w < 1200 ? 21 : 23,
                                      active ? ice : dim,
                                    ),
                                  label,
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Station extends StatelessWidget {
  const _Station(
    this.model,
    this.remote,
    this.motion,
    this.height,
    this.deckStore,
  );
  final ScreenModel model;
  final bool remote, motion;
  final double height;
  final DeckOrderStore? deckStore;
  @override
  Widget build(BuildContext context) {
    final f = model.frame;
    final size = MediaQuery.sizeOf(context), w = size.width;
    final phone = w <= 680, tablet = w > 680 && w < 1020;
    final alarm = f.alarms.isNotEmpty && !phone;
    final compact = !phone && (tablet || size.height <= 850 || alarm);
    final wings = Wings(model, remote: remote, compact: compact, phone: phone);
    final core = FlightInstrument(
      f,
      motion: motion,
      remote: remote,
      openQuantum: model.station == 'quantum'
          ? null
          : () => model.select('quantum'),
    );
    if (f.state.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              glyph('warn', 42, warn),
              const SizedBox(height: 16),
              Text(f.message, style: type(20)),
              const SizedBox(height: 12),
              Text('实时读数已清除 · 请检查主机或等待新帧', style: type(14, dim)),
            ],
          ),
        ),
      );
    }
    if (model.station == 'deck') {
      return DeckStation(
        model: model,
        remote: remote,
        motion: motion,
        height: height,
        store: deckStore,
      );
    }
    if (model.station != 'flight') return _detail(wings, core, f);
    if (f.unavailable case final scene?) {
      final menu = scene.station == 'perf';
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              glyph(menu ? 'cpu' : 'lock', 32, dim),
              Text(
                '${scene.reason} · ${menu ? '暂无驾驶数据' : '无驾驶仪表'}',
                style: type(20),
              ),
              Text(menu ? '进入游戏后等待有效数据。' : '先前舰船读数已清除。', style: type(15, dim)),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xff21383e),
                  foregroundColor: ink,
                ),
                onPressed: () => model.select(scene.station),
                child: Text(menu ? '查看性能' : '查看当前场景'),
              ),
            ],
          ),
        ),
      );
    }
    final vertical = phone
        ? 7.0
        : alarm
        ? 3.0
        : tablet
        ? 6.0
        : compact
        ? 7.0
        : (size.height * .016).clamp(8.0, 22.0);
    final gap = phone
        ? 15.0
        : alarm
        ? 6.0
        : compact
        ? 10.0
        : (size.height * .019).clamp(12.0, 24.0);
    final available = height - vertical * 2 - gap * 2 - 20 - (alarm ? 50 : 62);
    final coreMin = phone
        ? (f.mode == 'align' || f.mode == 'travel' ? 415.0 : 382.0)
        : 405.0;
    Widget wing(Widget child, double h) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: h),
      child: child,
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: vertical),
      child: Column(
        spacing: gap,
        children: [
          if (phone)
            Column(
              spacing: 24,
              children: [
                SizedBox(height: coreMin, child: core),
                wings.life,
                wings.port,
                wings.mission,
              ],
            )
          else if (tablet) ...[
            SizedBox(height: math.max(coreMin, available - 450), child: core),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: w * .07,
              children: [
                Expanded(child: wing(wings.port, 438)),
                Expanded(child: wing(wings.starboard, 438)),
              ],
            ),
          ] else
            LayoutBuilder(
              builder: (_, box) {
                final gutter = w < 1200 ? 16.0 : (w * .025).clamp(20.0, 58.0);
                final side = math.max(216.0, (box.maxWidth - 2 * gutter) / 4.7);
                final h = math.max(available, compact ? 465.0 : 558.0);
                Widget rack(Widget child, double bottom) => SizedBox(
                  width: side,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: w * .003),
                    child: wing(child, h - bottom),
                  ),
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: gutter,
                  children: [
                    rack(wings.port, size.height * .012),
                    Expanded(
                      child: SizedBox(height: h, child: core),
                    ),
                    rack(wings.starboard, 2),
                  ],
                );
              },
            ),
          SizedBox(height: phone ? null : 20, child: Brief(f)),
          StatusStrip(model),
        ],
      ),
    );
  }

  Widget _detail(Wings wings, Widget core, Frame f) {
    final s = f.state;
    Widget line(String label, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: type(14, dim))),
          Flexible(child: fitted(text, 16)),
        ],
      ),
    );
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 670),
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            switch (model.station) {
              'engineering' => wings.port,
              'mission' => wings.mission,
              'life' => wings.life,
              'combat' => Column(
                children: [
                  wings.cap('combat', '战斗与防御'),
                  line('舰体', reading(f.number('hull'), unit: '%')),
                  line('总盾', reading(f.number('shield'), unit: '%')),
                  for (final face in s['faces'] ?? [])
                    line('${face['name']}盾', reading(face['value'], unit: '%')),
                  line('武器预设', s['preset'] ?? '—'),
                  line(
                    '诱饵弹 / 噪声场',
                    '${reading(s['decoy'])} / ${reading(s['noise'])}',
                  ),
                  for (final (key, label) in [
                    ('missile', '导弹'),
                    ('hit', '受击'),
                    ('prox', '接近'),
                  ])
                    line(label, switch (s[key]) {
                      true => '告警',
                      false => '未报告威胁',
                      _ => '—',
                    }),
                ],
              ),
              'perf' => Column(
                children: [
                  wings.cap('perf', '性能监控'),
                  line('客户端', reading(s['debug']?['fps'], unit: ' FPS')),
                  line(
                    '服务器',
                    reading(s['debug']?['server']?['fps'], unit: ' FPS'),
                  ),
                  line(
                    '延迟',
                    reading(s['debug']?['network']?['ping_ms'], unit: ' ms'),
                  ),
                  if (s['debug'] == null)
                    const Text('未收到调试字段 · 请在游戏检查 Telemetry Debug Info'),
                ],
              ),
              'quantum' =>
                f.mode == 'align' || f.mode == 'travel'
                    ? SizedBox(
                        height: (height - 36).clamp(415.0, 680.0),
                        child: core,
                      )
                    : Column(
                        children: [
                          line('量子阶段', switch (s['phase']) {
                            1 => '关闭',
                            2 => '待机',
                            5 => '冷却',
                            _ => '—',
                          }),
                          line(
                            '目标校准',
                            reading(
                              f.progress('calibration')?.floor(),
                              unit: '%',
                            ),
                          ),
                          line(
                            '引擎启动',
                            reading(f.progress('spool')?.floor(), unit: '%'),
                          ),
                        ],
                      ),
              _ => const Text('此版本未接入历史记录。请在原版 Windows 黑匣子查看，设备配对不授予历史权限。'),
            },
          ],
        ),
      ),
    );
  }
}
