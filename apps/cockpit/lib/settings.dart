import 'dart:async';

import 'package:crypto/crypto.dart';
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
      address = TextEditingController(),
      code = TextEditingController();
  bool remember = false, trust = false, confirmed = false, refreshing = false;
  List<String> addresses = ['127.0.0.1'];
  String selected = '127.0.0.1';
  String? reviewing;
  List<int> root = [];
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
    for (final input in [secret, port, address, code]) {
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
                        remote: false,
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
          title: const Text('只共享给我在可信网络的设备，允许查看实时遥测，不含历史、余额和犯罪等级'),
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
    if (report['invite'] != null)
      _card([
        Text('单次邀请码 · ${report['remaining']} 秒有效', style: type(13, dim)),
        _proof(report['invite']['code'], 4),
      ])
    else
      action('添加设备', () => link.manage('invite')),
    for (final d in report['devices'])
      if (d['approved'] != true)
        _button(
          '核对 ${d['label']} 的配对',
          () => setState(() => reviewing = d['id']),
          primary: true,
        )
      else
        _card([
          Row(
            spacing: 8,
            children: [
              glyph('pad', 19, ink),
              Text('${d['label']}  ${d['proof']}', style: type(16)),
              const Spacer(),
              Text(d['online'] ? '在线' : '离线', style: type(13, dim)),
              if (d['manual'] == true) glyph('deck', 17, good),
            ],
          ),
          if (d['history'] != null && d['history'] != 'unavailable') ...[
            Text(switch (d['history']) {
              'requested' => '09 · 申请查看历史，等待你确认',
              'denied' => '09 · 已拒绝本次申请',
              'revoked' => '09 · 历史访问已撤销',
              'view' => '09 · 已允许查看及回放',
              'manage' => '09 · 可查看、启停和删除本机记录',
              _ => '09 · 历史未授权',
            }, style: type(14, d['history'] == 'requested' ? warn : dim)),
            Wrap(
              spacing: 6,
              children: [
                if (d['history'] != 'view')
                  action('仅允许查看历史', () => link.manage('history_view', d['id'])),
                if (d['history'] != 'manage')
                  _button(
                    '允许查看与管理',
                    link.busy
                        ? null
                        : () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: Text(
                                  '允许 ${d['label']} ${d['proof']} 管理黑匣子？',
                                ),
                                content: const Text(
                                  '仅本次配对。该设备可以查看历史、启停记录，并在设备端确认后永久删除电脑存档。不改变游戏操控权限。',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('取消'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('允许管理'),
                                  ),
                                ],
                              ),
                            );
                            if (ok == true && mounted) {
                              await link.run(
                                () => link.manage('history_manage', d['id']),
                              );
                            }
                          },
                  ),
                if (const {
                  'requested',
                  'view',
                  'manage',
                }.contains(d['history']))
                  action(
                    d['history'] == 'requested' ? '拒绝申请' : '撤销历史',
                    () => link.manage('history_revoke', d['id']),
                    destructive: true,
                  ),
              ],
            ),
          ] else
            Text('09 · 请用新版主机和显示端重新配对', style: type(14, dim)),
          Wrap(
            children: [
              action(
                '断开设备',
                () => link.manage('remove', d['id']),
                destructive: true,
              ),
            ],
          ),
        ]),
    _card([
      SelectableText(
        '手机 / 平板连接地址：${report['origin']}\n新版网页：${report['origin']}/v3/\n旧版网页：${report['origin']}/',
        style: type(14),
      ),
      Text('通过可信渠道传送公开证书，核对完整 SHA-256。不要忽略网页证书警告。', style: type(14, dim)),
      SelectableText(report['fingerprint'], style: type(13, ice)),
      action('导出公开证书', () async {
        final name = await link.host!.request('certificate', {
          'id': report['id'],
        });
        link.message = '已保存到下载目录：$name';
      }),
    ]),
  ];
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
          ]),
          _button('自定义状态栏', () => editStrip(context, link.screen)),
        ] else ...[
          Text('在电脑核对配对码', style: type(16, dim)),
          _proof(remote.proof, 3),
        ],
        action(
          remote.approved ? '断开本屏' : '取消配对',
          link.disconnect,
          destructive: remote.approved,
        ),
      ];
    }
    return [
      Text(
        '在 Windows 的「连接设置 → 我的设备」开启共享。请在电脑核对设备并确认本次手动操控。不要在此输入游戏口令。',
        style: type(15, dim),
      ),
      if (!kIsWeb) ...[
        if (link.appleMobile)
          Text(
            '首次连接请允许「本地网络」。若已拒绝，请在系统设置 → 隐私与安全性 → 本地网络中允许 VEGA，再手动配对。只在「文件」中选择证书，无需安装描述文件。',
            style: type(14, ice),
          ),
        field(address, '电脑显示的 https://地址:端口'),
        action('选择电脑导出的 .cer 证书', () async {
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
          final size = await file.length();
          if (size == 0 || size > 16384) throw const LinkError('不是有效的公开证书');
          final bytes = await file.readAsBytes();
          if (mounted) {
            setState(() {
              root = bytes;
              trust = false;
            });
          }
        }),
        if (root.isNotEmpty) ...[
          Text(
            'SHA-256  ${sha256.convert(root).toString().toUpperCase()}',
            style: type(14, ice),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('已与电脑核对完整指纹一致'),
            value: trust,
            onChanged: (v) => setState(() => trust = v!),
          ),
        ],
      ],
      field(code, '8 位邀请码', numeric: true, max: 8),
      action(
        '提交配对',
        () async {
          // A narrow iPad window is still a tablet on the host device list.
          final display = View.of(context).display;
          final side = link.appleMobile
              ? display.size.shortestSide / display.devicePixelRatio
              : MediaQuery.sizeOf(context).shortestSide;
          final pin = code.text;
          code.clear();
          await link.pair(
            kIsWeb ? Uri.base.origin : address.text,
            root,
            pin,
            kIsWeb
                ? 'browser'
                : side >= 600
                ? 'tablet'
                : 'phone',
          );
        },
        primary: true,
        enabled: kIsWeb || trust,
      ),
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
    final d = (link.sharing?['devices'] as List?)
        ?.where((item) => item['id'] == reviewing && item['approved'] == false)
        .firstOrNull;
    final screen = link.screen;
    void closeReview() => setState(() => reviewing = null);
    void decide(String action) {
      final id = reviewing;
      closeReview();
      unawaited(link.run(() => link.manage(action, id)));
    }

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
                child: d != null
                    ? ReviewDevice(
                        label: d['label'],
                        proof: d['proof'],
                        close: closeReview,
                        reject: () => decide('remove'),
                        capable: d['capable'] == true,
                        approve: () =>
                            decide(d['capable'] == true ? 'grant' : 'approve'),
                      )
                    : _Sheet(title, link.connected ? widget.close : null, [
                        if (!link.active)
                          ListenableBuilder(
                            listenable: screen,
                            builder: (_, child) => Text(
                              screen.frame.message,
                              style: type(14, ice),
                            ),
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
                              onChanged: (v) =>
                                  setState(() => screen.setMotion(v)),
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
                          '— 表示缺失；百分比由主机归一，进近、告警与跟随为应用判断。操控只在本次明确授权后可用，不含历史权限。',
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
                      ]),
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
  const _Sheet(this.title, this.close, this.contents);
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
                  Expanded(child: Text(title, style: type(21))),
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
    required this.close,
    this.capable = false,
  });
  final bool capable;
  final String label, proof;
  final VoidCallback close, approve, reject;
  @override
  Widget build(BuildContext context) => _Sheet('连接 $label？', close, [
    Text('核对 $label 上的六位数字。仅连接你自己的设备。', style: type(15, dim)),
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 19),
      child: _proof(proof, 3),
    ),
    Text(
      capable
          ? '配对后，$label可查看实时数据并手动操控游戏，不影响其他设备。仅本次会话有效，最长 8 小时，可从托盘断开。'
          : '$label只能查看实时数据，不能操控游戏。要使用 07，请在电脑主动连接游戏，再用新版客户端配对。',
      style: type(15, dim),
    ),
    const SizedBox(height: 2),
    Wrap(
      alignment: WrapAlignment.end,
      spacing: 12,
      children: [
        _button('拒绝', reject),
        _button(capable ? '确认配对' : '仅连接查看', approve, primary: true),
      ],
    ),
  ]);
}
