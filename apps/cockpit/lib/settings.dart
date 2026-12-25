import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'archive.dart';
import 'model.dart';
import 'panel.dart';
import 'remote.dart';
import 'skyline.dart';
import 'status_strip.dart';
import 'update/sheet.dart';

class Settings extends StatefulWidget {
  const Settings({super.key, required this.session, required this.close});
  final Session session;
  final VoidCallback close;
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  final secret = TextEditingController(),
      port = TextEditingController(text: '2942'),
      address = TextEditingController();
  bool remember = false,
      rememberScreen = true,
      confirmed = false,
      refreshing = false;
  List<String> addresses = ['127.0.0.1'];
  String selected = '127.0.0.1';
  Timer? timer;
  Session get link => widget.session;
  @override
  void initState() {
    super.initState();
    if (link.desktop) {
      timer = Timer.periodic(const Duration(seconds: 1), (_) async {
        if (link.sharing == null || link.busy || refreshing || !link.visible) {
          return;
        }
        refreshing = true;
        try {
          await link.manage('details');
        } catch (_) {
          if (mounted) {
            setState(() => link.message = '设备状态刷新失败 · 请停止共享后重试');
          }
        } finally {
          refreshing = false;
        }
      });
    }
  }

  @override
  void dispose() {
    timer?.cancel();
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

  List<Widget> computer() => [
    if (!link.active) ...[
      Text(
        '只访问本机游戏 · Local Only。请核对 SDK 5.0.4，开启 Game Telemetry。主动连接包含本次手动操控，需在游戏开启 Game Telemetry Actions。× 收至托盘，不可用时最小化。',
        style: type(15, dim),
      ),
      field(port, '本机端口', numeric: true, max: 5),
      field(secret, '遥测口令 · 非账号密码', hide: true),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('记住本机口令，下次只读连接'),
        value: remember,
        onChanged: link.vault && !link.saved
            ? (v) => setState(() => remember = v!)
            : null,
      ),
      action('连接游戏', () async {
        final n = int.tryParse(port.text) ?? 0;
        if (n < 1024 || n > 65535) throw const LinkError('端口须在 1024–65535 之间');
        final pass = secret.text;
        secret.clear();
        await link.connect({
          'secret': pass,
          'port': n,
          'remember': remember,
          'manual': true,
        });
      }, primary: true),
      if (link.saved) action('使用已保存的口令', () => link.connect()),
      if (link.host != null)
        _button(
          '09 · 本机存档',
          () => showDialog<void>(
            context: context,
            builder: (ctx) => Dialog.fullscreen(
              child: Scaffold(
                appBar: AppBar(title: const Text('09 · 本机存档')),
                body: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: ListenableBuilder(
                      listenable: link.screen,
                      builder: (_, _) => ArchiveStation(
                        link.screen,
                        key: ValueKey(link.screen.historyGeneration),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ] else ...[
      ListenableBuilder(
        listenable: link.screen,
        builder: (_, child) => Row(
          children: [
            Expanded(
              child: Text(
                link.screen.frame.state.isEmpty
                    ? link.screen.frame.message
                    : '本机已连接 · 本屏样本 #${link.screen.samples}',
                style: type(15),
              ),
            ),
            Text('Local Only', style: type(13, dim).copyWith(letterSpacing: 1)),
          ],
        ),
      ),
      Wrap(
        children: [_button('自定义状态栏', () => editStrip(context, link.screen))],
      ),
      Row(
        spacing: 8,
        children: [
          glyph('pad'),
          Text('我的设备', style: type(16)),
          const Spacer(),
          Text(
            link.sharing == null
                ? '未开启'
                : '${(link.sharing!['devices'] as List).length} / 8　共享中',
            style: type(13, dim),
          ),
        ],
      ),
      if (link.restored && link.sharing == null) ...[
        Text('电脑自动恢复的连接仅可查看。邀请设备前，请先主动连接游戏，启用本次手动操控。', style: type(15, warn)),
        if (link.saved)
          action('主动连接游戏', () => link.connect(), primary: true)
        else
          Text('请断开后重新输入本机口令。', style: type(14, dim)),
      ] else if (link.sharing == null) ...[
        action('查找私网地址', () async {
          final list = await link.host!.request('addresses') as List;
          if (mounted) {
            setState(() {
              addresses = ['127.0.0.1', ...list.cast<String>()];
              selected = addresses.first;
              confirmed = false;
            });
          }
        }),
        DropdownButton<String>(
          value: selected,
          isExpanded: true,
          items: [
            for (final ip in addresses)
              DropdownMenuItem(
                value: ip,
                child: Text(ip == '127.0.0.1' ? '仅本机自检' : ip),
              ),
          ],
          onChanged: (v) => setState(() {
            selected = v!;
            confirmed = false;
          }),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('只连接我在可信网络的设备。新版配对后可查看身份、余额、犯罪等级和分片，手动操控并管理黑匣子。'),
          value: confirmed,
          onChanged: (v) => setState(() => confirmed = v!),
        ),
        action(
          '开启共享并生成邀请',
          () async {
            await link.share(selected);
            confirmed = false;
          },
          primary: true,
          enabled: confirmed,
        ),
      ] else
        ...devices(link.sharing!),
    ],
    Wrap(
      spacing: 9,
      runSpacing: 8,
      children: [
        if (link.active)
          action('断开游戏并停止共享', link.disconnect, destructive: true),
        if (link.vault) action('忘记本机口令', link.forget),
      ],
    ),
    Wrap(
      alignment: WrapAlignment.end,
      spacing: 10,
      runSpacing: 8,
      children: [
        if (link.sharing != null)
          action('停止共享', () => link.manage('stop'), destructive: true),
        if (link.host != null)
          action('彻底退出', link.host!.quit, destructive: true),
        if (link.connected) _button('返回', widget.close),
      ],
    ),
  ];
  List<Widget> devices(Json report) => [
    for (final d in report['devices'])
      if (d['approved'] != true)
        ReviewDevice(
          key: ValueKey(d['id']),
          label: d['label'],
          proof: d['proof'],
          capable: d['capable'] == true,
          remember: d['remember'] == true,
          reject: link.busy
              ? null
              : () => link.run(() => link.manage('remove', d['id'])),
          approve: link.busy
              ? null
              : () => link.run(
                  () => link.manage(
                    d['capable'] == true ? 'grant' : 'approve',
                    d['id'],
                  ),
                ),
        )
      else
        _card([
          Row(
            spacing: 8,
            children: [
              glyph('pad', 19, ink),
              Expanded(
                child: Text('${d['label']}  ${d['proof']}', style: type(16)),
              ),
              Text(d['online'] ? '在线' : '离线', style: type(13, dim)),
              if (d['manual'] == true) glyph('deck', 17, good),
            ],
          ),
          action(
            d['remember'] == true ? '移除并忘记设备' : '断开设备',
            () => link.manage('remove', d['id']),
            destructive: true,
          ),
        ]),
    _card([
      SelectableText('浏览器：${report['origin']}/v3/', style: type(14)),
      Text('手机或平板首次连接：粘贴连接信息，或导入下面的连接文件。请直接传给自己的设备。', style: type(14, dim)),
      if (report['connection'] is String)
        action('复制连接信息', () async {
          await Clipboard.setData(ClipboardData(text: report['connection']));
          link.message = '已复制主机地址和公开证书';
        }, primary: true),
      action('导出连接文件', () async {
        final name = await link.host!.request('certificate', {
          'id': report['id'],
        });
        link.message = '已保存到下载目录：$name';
      }),
      ExpansionTile(
        title: const Text('证书指纹与旧版邀请'),
        children: [
          SelectableText(report['fingerprint'], style: type(13, ice)),
          if (report['invite'] != null) ...[
            Text('旧版邀请码 · ${report['remaining']} 秒有效', style: type(13, dim)),
            _proof(report['invite']['code'], 4),
          ] else
            action('生成旧版邀请', () => link.manage('invite')),
        ],
      ),
    ]),
  ];

  Future<void> connectScreen(String origin, List<int> root) {
    final display = View.of(context).display;
    final side = link.appleMobile
        ? display.size.shortestSide / display.devicePixelRatio
        : MediaQuery.sizeOf(context).shortestSide;
    return link.pair(
      origin,
      root,
      '',
      kIsWeb
          ? 'browser'
          : side >= 600
          ? 'tablet'
          : 'phone',
      remember: rememberScreen,
    );
  }

  Future<void> importConnection() async {
    final file = await openFile(
      acceptedTypeGroups: link.appleMobile
          ? const [
              XTypeGroup(
                label: 'Windows 公开证书',
                uniformTypeIdentifiers: ['public.x509-certificate'],
              ),
            ]
          : const [],
    );
    if (file == null) return;
    final name = RegExp(r'^VEGA-([0-9.]+)-(\d+)-').firstMatch(file.name);
    if (name == null) throw const LinkError('请使用电脑新导出的连接文件，保留原文件名');
    final size = await file.length();
    if (size == 0 || size > 16384) throw const LinkError('不是有效的公开证书');
    final bytes = await file.readAsBytes();
    if (mounted) await connectScreen('https://${name[1]}:${name[2]}', bytes);
  }

  List<Widget> mobile() {
    final remote = link.remote;
    if (remote != null && !remote.ended) {
      return [
        if (remote.approved) ...[
          _card([
            Text('Windows 主机', style: type(17)),
            Text(
              '本屏　${link.screen.pinned == null ? '跟随场景' : '固定 · ${stations[link.screen.station]}'}',
              style: type(15, dim),
            ),
            if (link.remembered) Text('已记住 · 下次打开自动连接', style: type(14, good)),
          ]),
          _button('自定义状态栏', () => editStrip(context, link.screen)),
        ] else if (remote.restoring || link.remembered)
          Text('正在自动连接 ${remote.origin.host}', style: type(16, dim))
        else ...[
          Text('首次连接 · 请在电脑确认下方数字', style: type(16, dim)),
          _proof(remote.proof, 3),
        ],
        action(
          link.remembered
              ? '断开并忘记本屏'
              : remote.approved
              ? '断开本屏'
              : '取消配对',
          link.disconnect,
          destructive: remote.approved,
        ),
      ];
    }
    return [
      Text('在电脑「我的设备」开启共享。首次连接只需在电脑确认一次，无需输入游戏口令。', style: type(15, dim)),
      if (!kIsWeb) ...[
        if (link.appleMobile)
          Text(
            '首次连接请允许「本地网络」。若已拒绝，请在系统设置 → 隐私与安全性 → 本地网络中允许 VEGA。无需安装描述文件。',
            style: type(14, ice),
          ),
        TextField(
          controller: address,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {}),
          inputFormatters: [LengthLimitingTextInputFormatter(22500)],
          decoration: const InputDecoration(labelText: '粘贴电脑复制的连接信息'),
        ),
      ],
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('记住本屏，下次自动连接'),
        value: rememberScreen,
        onChanged: (v) => setState(() => rememberScreen = v!),
      ),
      action(
        '连接电脑',
        () async {
          if (kIsWeb) return connectScreen(Uri.base.origin, const []);
          final info = parseConnection(address.text);
          await connectScreen(info.origin, info.root);
        },
        primary: true,
        enabled: kIsWeb || address.text.trim().isNotEmpty,
      ),
      if (!kIsWeb) action('导入电脑连接文件', importConnection),
    ];
  }

  Future<void> license() async {
    final text = await Future.wait(
      [
        'SDK-LICENSE.txt',
        'sc-notice.txt',
        'OFL.txt',
        'Arimo-OFL.txt',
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
    final title = link.desktop
        ? (link.active ? 'Windows · 设备管理' : '连接游戏')
        : (link.connected ? '本屏 · 连接设置' : '连接到 Windows');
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
                  link,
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
                    if (link.desktop) ...computer() else ...mobile(),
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
                            if (kIsWeb ||
                                link.appleMobile ||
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
                      '— 表示缺失；百分比由主机归一，进近、告警与跟随为应用判断。新版配对后可手动操控并管理黑匣子。',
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

Widget _card(List<Widget> children) => Material(
  color: const Color(0xff102332),
  borderRadius: BorderRadius.circular(20),
  child: Padding(
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: children,
    ),
  ),
);
Widget _proof(String code, int split) => Center(
  child: Text(
    code.length == 2 * split
        ? '${code.substring(0, split)} ${code.substring(split)}'
        : code,
    style: type(31, warn, FontWeight.bold).copyWith(letterSpacing: 3),
  ),
);

class _Sheet extends StatelessWidget {
  const _Sheet(this.title, this.close, this.session, this.contents);
  final Session session;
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
                          onPressed: () => showUpdates(context, session),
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

class ReviewDevice extends StatelessWidget {
  const ReviewDevice({
    super.key,
    required this.label,
    required this.proof,
    required this.reject,
    required this.approve,
    required this.capable,
    required this.remember,
  });
  final bool capable, remember;
  final String label, proof;
  final VoidCallback? approve, reject;
  @override
  Widget build(BuildContext context) => _card([
    Text('核对$label上的六位数字', style: type(16)),
    _proof(proof, 3),
    Text(
      capable
          ? '确认后可查看个人数据、手动操控和管理黑匣子（含删除电脑存档）。${remember ? '将记住本屏，开启共享后可自动连接，直到移除。' : '仅本次连接有效。'}'
          : '旧版设备仅可查看实时仪表。',
      style: type(14, dim),
    ),
    Wrap(
      spacing: 8,
      children: [
        _button('拒绝', reject),
        _button(capable ? '确认配对' : '仅连接查看', approve, primary: true),
      ],
    ),
  ]);
}
