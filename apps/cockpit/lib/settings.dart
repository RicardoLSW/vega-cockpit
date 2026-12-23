import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'instruments.dart';
import 'remote.dart';
import 'model.dart';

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
  }) {
    final press = link.busy || !enabled ? null : () => link.run(work);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: primary
          ? FilledButton(onPressed: press, child: Text(label))
          : OutlinedButton(onPressed: press, child: Text(label)),
    );
  }

  Widget field(
    TextEditingController ctrl,
    String text, {
    bool hide = false,
    bool numeric = false,
    int max = 128,
  }) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: TextField(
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
    ),
  );
  List<Widget> computer() => [
    const Text(
      '只访问本机游戏 · Local Only。首次使用请核对 SDK 5.0.4，开启 Game Telemetry。× 收至托盘，不可用时最小化。',
    ),
    if (!link.active) ...[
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
        await link.connect({'secret': pass, 'port': n, 'remember': remember});
      }, primary: true),
      if (link.saved) action('使用已保存的口令', () => link.connect()),
    ] else ...[
      action('断开游戏并停止共享', link.disconnect),
      if (link.saved) action('使用已保存的口令重新连接（停止共享）', () => link.connect()),
      const SizedBox(height: 12),
      Text('我的设备', style: type(19)),
      if (link.sharing == null) ...[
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
    if (link.vault) action('忘记本机口令', link.forget),
    if (link.host != null) action('退出 VEGA', link.host!.quit),
  ];
  List<Widget> devices(Json report) => [
    SelectableText(
      'Android 主机：${report['origin']}\n新版网页：${report['origin']}/v3/\n旧版网页：${report['origin']}/',
    ),
    const SizedBox(height: 12),
    const Text('通过可信渠道传送公开证书，并逐字核对 SHA-256。不要忽略网页证书警告。'),
    SelectableText(report['fingerprint'], style: type(13, ice)),
    action('导出公开证书', () async {
      final name = await link.host!.request('certificate', {
        'id': report['id'],
      });
      link.message = '已保存到下载目录：$name';
    }),
    if (report['invite'] != null)
      Text(
        '邀请码  ${report['invite']['code']}   ·   ${report['remaining']} 秒',
        style: type(18),
      ),
    action('生成新邀请', () => link.manage('invite')),
    for (final device in report['devices'])
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: [
          Text(
            '${device['label']}  ${device['proof']} · ${device['approved']
                ? device['online']
                      ? '在线'
                      : '离线'
                : '请核对设备上的六位码'}',
          ),
          if (!device['approved'])
            action('核对一致，确认配对', () => link.manage('approve', device['id'])),
          action(
            device['approved'] ? '断开设备' : '拒绝',
            () => link.manage('remove', device['id']),
          ),
        ],
      ),
    action('停止共享', () => link.manage('stop')),
  ];
  List<Widget> mobile() {
    final remote = link.remote;
    if (remote != null && !remote.ended) {
      return [
        Text(remote.approved ? '设备已连接' : '在电脑核对配对码', style: type(21)),
        if (!remote.approved) Text(remote.proof, style: type(34, ice)),
        action(remote.approved ? '断开设备' : '取消配对', link.disconnect),
      ];
    }
    return [
      const Text('在 Windows 的「连接设置 → 我的设备」开启共享。配对只允许查看实时数据；不要在此输入游戏口令。'),
      if (!kIsWeb) ...[
        field(address, '电脑显示的 https://地址:端口'),
        action('选择电脑导出的 .cer 证书', () async {
          final file = await openFile();
          if (file == null) return;
          if (await file.length() > 16384) throw const LinkError('不是有效的公开证书');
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
          final pin = code.text;
          code.clear();
          await link.pair(
            kIsWeb ? Uri.base.origin : address.text,
            root,
            pin,
            kIsWeb
                ? 'browser'
                : MediaQuery.sizeOf(context).shortestSide >= 600
                ? 'tablet'
                : 'phone',
          );
        },
        primary: true,
        enabled: kIsWeb || trust,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        const Sky(),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Material(
                color: night.withValues(alpha: .94),
                borderRadius: BorderRadius.circular(26),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 540),
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          glyph('flight', 28),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'VEGA   /   ${link.desktop ? '本机连接' : '连接主机'}',
                              style: type(20),
                            ),
                          ),
                          if (link.connected)
                            IconButton(
                              tooltip: '返回驾驶舱',
                              onPressed: widget.close,
                              icon: const Icon(Icons.close),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ListenableBuilder(
                        listenable: link.screen,
                        builder: (_, child) => Text(
                          link.screen.frame.message,
                          style: type(15, ice),
                        ),
                      ),
                      if (link.message.isNotEmpty)
                        SelectableText(
                          link.message,
                          style: type(15, const Color(0xffffcc91)),
                        ),
                      if (link.busy) const LinearProgressIndicator(),
                      const SizedBox(height: 14),
                      if (link.desktop) ...computer() else ...mobile(),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('仪表动效'),
                        value: link.screen.motion,
                        onChanged: (v) =>
                            setState(() => link.screen.setMotion(v)),
                      ),
                      const Text(
                        '— 表示缺失；百分比由主机归一，进近、告警与跟随为应用判断。配对不授予游戏操作或历史权限。',
                      ),
                      TextButton(
                        onPressed: () async {
                          final legal = await Future.wait(
                            ['sc-notice.txt', 'OFL.txt'].map(
                              (name) => rootBundle.loadString('assets/$name'),
                            ),
                          );
                          if (context.mounted) {
                            showDialog<void>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('来源与许可'),
                                content: SingleChildScrollView(
                                  child: Text(legal.join('\n\n')),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text('关闭'),
                                  ),
                                ],
                              ),
                            );
                          }
                        },
                        child: const Text('非官方应用 · 星际公民图标与字体许可'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
