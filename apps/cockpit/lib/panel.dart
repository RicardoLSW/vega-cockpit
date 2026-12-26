import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'deck.dart';
import 'instruments.dart';
import 'model.dart';
import 'skyline.dart';
import 'status_strip.dart';
import 'stations.dart';
import 'wings.dart';

const _icons = ['flight', 'combat', 'power', 'perf'];
const _titles = ['综合驾驶舱', '战斗防御', '舰船工程', '性能监控'];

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
    // Only the editor dialog resizes for its keyboard, not the dock beneath.
    resizeToAvoidBottomInset: false,
    body: CallbackShortcuts(
      bindings: {
        for (int i = 0; i < stations.length; i++)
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
            final flying =
                id == 'flight' &&
                frame.state.isNotEmpty &&
                frame.unavailable == null;
            return Stack(
              children: [
                Sky(
                  active: flying,
                  moving: flying && motion && model.ambient && !alarm,
                  warp: frame.mode == 'travel',
                ),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (safe, box) {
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
                      final content = Column(
                        children: [
                          ?banner,
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: pad),
                            child: MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.5,
                              child: _Header(model, onSettings, window),
                            ),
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
                                          offset: Offset((1 - v) * 14, 0),
                                          child: child,
                                        ),
                                    child: _Station(
                                      model,
                                      remote,
                                      motion,
                                      constraints.maxHeight,
                                      onSettings,
                                    ),
                                  );
                                  return SingleChildScrollView(
                                    key: ValueKey((id, model.alarmVisit)),
                                    child: content,
                                  );
                                },
                              ),
                            ),
                          ),
                          if (flying)
                            Padding(
                              padding: EdgeInsets.fromLTRB(pad, 4, pad, 5),
                              child: CockpitDeck(
                                model: model,
                                remote: remote,
                                store: deckStore,
                              ),
                            ),
                          _Navigation(model, onSettings, pad),
                        ],
                      );
                      return MediaQuery(
                        data: MediaQuery.of(safe).copyWith(size: box.biggest),
                        child: content,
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
    final rawName = s['debug']?['shard_name'];
    final shardName = rawName is String ? rawName.trim() : '';
    final showShard = model.station == 'flight' && active;
    final shard = Tooltip(
      message: shardName.isEmpty ? '未收到片区名称，请检查游戏 Debug Info' : shardName,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('片区  ', style: type(phone ? 11 : 13, dim)),
          Flexible(
            child: Text(
              shardName.isEmpty ? '—' : shardName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type(phone ? 12 : 14),
            ),
          ),
        ],
      ),
    );
    final caption = Row(
      mainAxisSize: MainAxisSize.min,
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
              // A resize can constrain this row before MediaQuery updates.
              child: LayoutBuilder(
                builder: (_, box) {
                  final titleWidth = MediaQuery.textScalerOf(context)
                      .scale(w >= 816 ? 470 : 300);
                  final stacked = phone || box.maxWidth * .66 < titleWidth;
                  final title = Align(
                    alignment: Alignment.centerLeft,
                    child: !phone && box.maxWidth >= titleWidth
                        ? caption
                        : FittedBox(fit: BoxFit.scaleDown, child: caption),
                  );
                  if (!showShard) return title;
                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: title),
                        Expanded(
                          flex: 2,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: SizedBox(width: box.maxWidth, child: shard),
                          ),
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: title),
                      SizedBox(width: box.maxWidth * .34, child: shard),
                    ],
                  );
                },
              ),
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
              onPressed: model.inspectAlarm,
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
    final columns = stations.length + (phone ? 1 : 0);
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
                            if (!phone)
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
                            onPressed: () => item.key == 'settings'
                                ? settings()
                                : model.select(item.key),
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
    this.settings,
  );
  final ScreenModel model;
  final bool remote, motion;
  final double height;
  final VoidCallback settings;

  Widget notice({
    required String icon,
    required String title,
    required String detail,
    required String action,
    required VoidCallback onPressed,
    Color color = ice,
  }) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: height),
    child: Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 540),
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            glyph(icon, 44, color),
            Text(title, style: type(23), textAlign: TextAlign.center),
            Text(
              detail,
              style: type(16, dim).copyWith(height: 1.5),
              textAlign: TextAlign.center,
            ),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: track,
                foregroundColor: ink,
                minimumSize: const Size(148, 48),
              ),
              onPressed: onPressed,
              child: Text(action),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final f = model.frame;
    final size = MediaQuery.sizeOf(context), w = size.width;
    final phone = w <= 680, tablet = w > 680 && w < 1020;
    final alarm = f.alarms.isNotEmpty && !phone;
    final compact =
        !phone && (tablet || size.height <= 850 || (alarm && height < 600));
    if (f.state.isEmpty) {
      return notice(
        icon: 'link',
        color: warn,
        title: f.message,
        detail: f.linkHint ?? '实时读数已清除 · 请检查游戏或等待新帧',
        action: '连接设置',
        onPressed: settings,
      );
    }
    if (f.unavailableFor(model.station) case final scene?) {
      final menu = scene.station == 'perf';
      final explanation = model.station == 'flight'
          ? (menu ? '暂无驾驶数据' : '无驾驶仪表')
          : menu
          ? '暂无角色或舰船'
          : '${_titles[stations.keys.toList().indexOf(model.station)]}暂不可用';
      return notice(
        icon: menu ? 'cpu' : 'lock',
        title: '${scene.reason} · $explanation',
        detail: menu ? '进入游戏后等待有效数据。' : '已保留本屏固定选择，场景恢复后自动显示。',
        action: menu ? '查看性能' : '查看当前场景',
        onPressed: () => model.select(scene.station),
      );
    }
    final flying = model.station == 'flight' && f.unavailable == null;
    // Only spend spare height below the header and alarm. The portrait flight
    // layout reserves that space for the central instrument, not the wings.
    final extra = switch ((phone, tablet, flying)) {
      (true, _, _) || (_, true, true) => 0.0,
      (_, _, true) => math.min((height - 630) / 165, (w - 1160) / 500),
      (_, true, _) => (height - 820) / 340,
      _ => (height - 520) / 220,
    };
    final wings = Wings(
      model,
      compact: compact,
      phone: phone,
      room: extra.clamp(0.0, 1.8),
    );
    if (!flying) return LiveStation(wings, motion, tablet: tablet);
    final core = FlightInstrument(f, motion: motion, remote: remote);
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
    final available = height - vertical * 2 - gap - 20;
    final coreMin = phone
        ? (f.mode == 'align' || f.mode == 'travel' ? 415.0 : 382.0)
        : 405.0;
    // On portrait tablets leave space for the strip and both columns below.
    final tabletCenter = math.max(coreMin + 48, available - 320);
    // Keep the strip outside the animated flight/quantum replacement.
    Widget center(double h) => SizedBox(
      height: h,
      child: Column(
        children: [
          Expanded(child: core),
          wings.systems,
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: vertical),
      child: Column(
        spacing: gap,
        children: [
          if (phone) ...[
            Column(
              children: [
                SizedBox(height: coreMin, child: core),
                wings.systems,
              ],
            ),
            wings.mission,
            wings.life,
          ] else if (tablet) ...[
            center(tabletCenter),
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: math.max(0, available - tabletCenter - gap),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: w * .07,
                children: [
                  Expanded(child: wings.life),
                  Expanded(child: wings.mission),
                ],
              ),
            ),
          ] else
            LayoutBuilder(
              builder: (_, box) {
                final gutter = w < 1200 ? 16.0 : (w * .025).clamp(20.0, 58.0);
                final side = math.max(216.0, (box.maxWidth - 2 * gutter) / 4.7);
                final h = math.max(available, compact ? 465.0 : 558.0);
                Widget rack(Widget child) => SizedBox(
                  width: side,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: w * .003),
                    child: child,
                  ),
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: gutter,
                  children: [
                    rack(wings.life),
                    Expanded(child: center(h)),
                    rack(wings.mission),
                  ],
                );
              },
            ),
          SizedBox(height: phone ? null : 20, child: Brief(f)),
        ],
      ),
    );
  }
}
