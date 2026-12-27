import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'panel.dart';
import 'remote.dart';
import 'skyline.dart';
import 'update/sheet.dart';

class Settings extends StatefulWidget {
  const Settings({
    super.key,
    required this.session,
    required this.close,
    this.onUpdates,
  });
  final VoidCallback? onUpdates;
  final Session session;
  final VoidCallback close;
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  final secret = TextEditingController(),
      port = TextEditingController(text: '2942'),
      address = TextEditingController();
  bool remember = false;
  Session get link => widget.session;
  @override
  void dispose() {
    for (final input in [secret, port, address]) {
      input.dispose();
    }
    super.dispose();
  }

  Widget action(
    String label,
    Future<void> Function() work, {
    bool enabled = true,
    bool primary = false,
    bool destructive = false,
  }) => _button(
    label,
    link.busy || !enabled ? null : () => link.run(work),
    primary: primary,
    destructive: destructive,
  );
  Widget field(
    TextEditingController ctrl,
    String text, {
    bool hide = false,
    bool numeric = false,
    int max = 128,
  }) => TextField(
    controller: ctrl,
    obscureText: hide,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    keyboardType: numeric ? TextInputType.number : TextInputType.text,
    inputFormatters: [
      if (numeric) FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(max),
    ],
    decoration: InputDecoration(labelText: text),
  );

  List<Widget> connection() => [
    if (!link.active) ...[
      Text(
        link.desktop
            ? '直连本机游戏 · 开启 Game Telemetry。仅此电脑使用时可保持 Local Only。× 收至托盘。'
            : '无需运行 Windows 版 VEGA。在游戏开启 Game Telemetry，将 Local Services Access 设为 External。仅用于自己的可信私网，游戏链路不加密。${link.appleMobile ? '请允许本地网络访问。' : ''}',
        style: type(15, dim),
      ),
      if (!link.desktop) field(address, '游戏电脑 IPv4', max: 15),
      field(port, '遥测端口', numeric: true, max: 5),
      field(secret, '遥测口令 · 非账号密码', hide: true),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('记住遥测口令，下次自动连接'),
        value: remember,
        onChanged: link.vault && !link.saved
            ? (v) => setState(() => remember = v!)
            : null,
      ),
      if (link.saved) Text('已保存一组连接。更换前请先忘记旧口令。', style: type(14, dim)),
      action('连接游戏', () async {
        final n = int.tryParse(port.text) ?? 0;
        if (n < 1024 || n > 65535) throw const LinkError('端口须在 1024–65535 之间');
        final pass = secret.text;
        secret.clear();
        await link.connect({
          if (!link.desktop) 'address': address.text.trim(),
          'secret': pass,
          'port': n,
          'remember': remember && !link.saved,
          'manual': true,
        });
      }, primary: true),
      if (link.saved) action('使用已保存的口令', () => link.connect()),
    ] else
      ListenableBuilder(
        listenable: link.screen,
        builder: (_, _) {
          final frame = link.screen.frame;
          return Text(
            frame.state.isEmpty
                ? [frame.message, ?frame.linkHint].join('\n')
                : '游戏已直连 · 本屏样本 #${link.screen.samples}',
            style: type(15),
          );
        },
      ),
    Wrap(
      spacing: 9,
      runSpacing: 8,
      children: [
        if (link.active) action('断开游戏', link.disconnect, destructive: true),
        if (link.vault) action('忘记遥测口令', link.forget),
        if (link.desktop && link.host != null)
          action('彻底退出', link.host!.quit, destructive: true),
        if (link.connected) _button('返回', widget.close),
      ],
    ),
  ];
  Future<void> license() async {
    final text = await Future.wait(
      [
        'SDK-LICENSE.txt',
        'sc-notice.txt',
        'OFL.txt',
        'Inconsolata-OFL.txt',
      ].map((name) => rootBundle.loadString('assets/$name')),
    );
    if (mounted) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('来源与许可'),
          content: SingleChildScrollView(child: Text(text.join('\n\n'))),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = link.screen;
    final title = link.active ? '本屏 · 连接设置' : '连接游戏';
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          if (!link.connected) const Sky(),
          const Positioned.fill(child: ColoredBox(color: Color(0xcc030810))),
          if (screen.window != null)
            SafeArea(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => screen.window!.drag(),
                child: SizedBox(
                  height: 48,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: WindowButtons(screen.window!),
                  ),
                ),
              ),
            ),
          SafeArea(
            minimum: EdgeInsets.only(top: screen.window == null ? 0 : 48),
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: _Sheet(
                  title,
                  link.connected ? widget.close : null,
                  widget.onUpdates ?? () => showUpdates(context, link),
                  [
                    if (!link.active)
                      ListenableBuilder(
                        listenable: screen,
                        builder: (_, child) =>
                            Text(screen.frame.message, style: type(14, ice)),
                      ),
                    if (link.message.isNotEmpty)
                      SelectableText(link.message, style: type(15, warn)),
                    if (link.busy) const LinearProgressIndicator(),
                    ...connection(),
                    Row(
                      children: [
                        Expanded(child: Text('仪表动效', style: type(14, dim))),
                        Switch(
                          key: const ValueKey('instrument-motion'),
                          value: screen.motion,
                          onChanged: (v) => setState(() => screen.setMotion(v)),
                        ),
                        if (screen.motion)
                          TextButton(
                            onPressed: () => setState(
                              () => screen.setAmbient(!screen.ambient),
                            ),
                            child: Text(
                              screen.ambient ? '完整动效' : '仅仪表',
                              style: type(14, ice),
                            ),
                          ),
                      ],
                    ),
                    if (screen.reminders case final alerts?)
                      ListenableBuilder(
                        listenable: alerts,
                        builder: (_, _) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '本屏中文告警 · 仅离线语音',
                                    style: type(14, dim),
                                  ),
                                ),
                                Switch(
                                  value: alerts.voice,
                                  onChanged: alerts.setVoice,
                                ),
                              ],
                            ),
                            if (alerts.voiceHint.isNotEmpty)
                              Text(alerts.voiceHint, style: type(13, warn)),
                            if (link.appleMobile ||
                                defaultTargetPlatform ==
                                    TargetPlatform.android) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '开火与失速振动 · 支持的设备',
                                      style: type(14, dim),
                                    ),
                                  ),
                                  Switch(
                                    value: alerts.vibration,
                                    onChanged: alerts.setVibration,
                                  ),
                                ],
                              ),
                              if (alerts.vibrationHint.isNotEmpty)
                                Text(
                                  alerts.vibrationHint,
                                  style: type(13, warn),
                                ),
                            ],
                          ],
                        ),
                      ),
                    Text(
                      '— 表示缺失；进近、告警与跟随为应用判断。手动操控需游戏开启 Game Telemetry Actions。',
                      style: type(13, dim),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: license,
                        child: Text(
                          '▶  星际公民图标与字体 · 来源与许可',
                          style: type(14, ice),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _button(
  String label,
  VoidCallback? onTap, {
  bool primary = false,
  bool destructive = false,
}) {
  if (primary) return FilledButton(onPressed: onTap, child: Text(label));
  return TextButton(
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      backgroundColor: destructive
          ? const Color(0xff422a2a)
          : const Color(0xff21383e),
      foregroundColor: destructive ? danger : ink,
    ),
    onPressed: onTap,
    child: Text(label),
  );
}

class _Sheet extends StatelessWidget {
  const _Sheet(this.title, this.close, this.onUpdates, this.contents);
  final VoidCallback onUpdates;
  final String title;
  final VoidCallback? close;
  final List<Widget> contents;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 570),
    child: Material(
      color: const Color(0xff101f26),
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: const Color(0xff1a3039),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(title, style: type(21)),
                        TextButton(
                          onPressed: onUpdates,
                          child: Text('版本与更新', style: type(14, ice)),
                        ),
                      ],
                    ),
                  ),
                  if (close != null)
                    IconButton(
                      tooltip: '关闭面板',
                      onPressed: close,
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xff21383e),
                      ),
                      icon: const Icon(Icons.close, size: 15),
                    )
                  else
                    logo(),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: contents,
            ),
          ),
        ],
      ),
    ),
  );
}
