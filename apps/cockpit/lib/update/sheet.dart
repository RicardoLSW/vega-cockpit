import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../remote.dart';
import '../skyline.dart';
import 'release.dart';
import 'native_update.dart' as platform;

Future<void> showUpdates(
  BuildContext context,
  Session session, {
  Phase? initial,
  platform.UpdateJob? controller,
}) async {
  final version =
      controller?.current ?? await rootBundle.loadString('assets/version.txt');
  if (!context.mounted) return;
  final job = controller ?? platform.UpdateJob(session, version);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => ListenableBuilder(
      listenable: job,
      builder: (_, _) => UpdateSheet(
        key: ValueKey(job.startupBusy),
        current: version,
        target: job.platform,
        hasReleaseKey: job.hasReleaseKey,
        startup: initial == null ? controller : null,
        initial: initial,
        run: job.run,
        cancel: job.cancel,
      ),
    ),
  );
}

class UpdateSheet extends StatefulWidget {
  const UpdateSheet({
    super.key,
    required this.current,
    required this.target,
    required this.run,
    required this.cancel,
    this.initial,
    this.close,
    this.openPage,
    this.hasReleaseKey = releaseKey != '',
    this.startup,
  });
  final platform.UpdateJob? startup;
  final Target target;
  final bool hasReleaseKey;
  final String current;
  final Future<Release> Function(bool, Progress) run;
  final VoidCallback cancel;
  final Phase? initial;
  final VoidCallback? close;
  final Future<bool> Function(Uri)? openPage;
  @override
  State<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<UpdateSheet> {
  late Phase? phase = widget.initial;
  late Release? release = widget.startup?.ready;
  bool get prepared => found && release == widget.startup?.ready;
  bool get prefetching => widget.startup?.startupBusy ?? false;
  UpdateFailure? failure;
  Timer? timer;
  int remaining = 0, generation = 0, received = 0;
  int? total;
  String? next;
  bool expanded = false, automatic = false;
  Target get target => widget.target;
  int? get comparison => release?.compare(widget.current);
  bool get found => comparison == 1 && phase == null && failure == null;
  bool get canInstall => target.automatic && widget.hasReleaseKey;
  bool get manualOnly => target.automatic && !canInstall;
  String get officialPage => manualOnly && found
      ? '$releasesPage/tag/v${release!.version}'
      : releasesPage;
  bool get cancellable =>
      widget.initial == null &&
      [Phase.checking, Phase.downloading, Phase.verifying].contains(phase);
  bool get locked =>
      [Phase.installing, Phase.restarting, Phase.system].contains(phase) ||
      widget.initial == Phase.verifying;
  void close() {
    if (!locked) (widget.close ?? () => Navigator.of(context).pop())();
  }

  @override
  void dispose() {
    generation++;
    if (cancellable) widget.cancel();
    timer?.cancel();
    super.dispose();
  }

  void cancel() {
    generation++;
    widget.cancel();
    setState(() {
      phase = null;
      next = null;
    });
  }

  bool showAddress = false;
  Future<void> openReleases() async {
    final id = generation;
    final url = Uri.parse(officialPage);
    try {
      final opened =
          await (widget.openPage?.call(url) ??
              launchUrl(url, mode: LaunchMode.externalApplication));
      if (opened) return;
    } on Exception {
      // A system URL handler isn't always available. Allow copying instead.
    }
    if (mounted && generation == id) setState(() => showAddress = true);
  }

  Future<void> start(bool update) async {
    if (phase != null || remaining > 0) return;
    final id = ++generation;
    setState(() {
      release = null;
      showAddress = false;
      failure = null;
      phase = Phase.checking;
      automatic = update;
      next = null;
    });
    try {
      final checked = await widget.run(update, (
        value, {
        version,
        received = 0,
        total,
      }) {
        if (!mounted || generation != id) return;
        setState(() {
          phase = value;
          next = version;
          this.received = received;
          this.total = total;
        });
      });
      if (!mounted || id != generation) return;
      setState(() {
        release = checked;
        if (!locked) phase = null;
      });
    } on Object catch (error) {
      if (!mounted || id != generation) return;
      setState(() {
        phase = null;
        next = null;
        failure = error is UpdateFailure ? error : offline;
        remaining = failure!.wait;
      });
      if (remaining > 0) {
        timer = Timer.periodic(const Duration(seconds: 1), (t) {
          setState(() => remaining--);
          if (remaining == 0) t.cancel();
        });
      }
    }
  }

  String get title =>
      failure?.title ??
      switch (phase) {
        Phase.checking => '正在检查更新',
        Phase.downloading => '正在下载更新',
        Phase.verifying => '正在校验更新包',
        Phase.installing => '正在安装更新',
        Phase.restarting => '正在重启 VEGA',
        Phase.system => '等待系统确认',
        Phase.success => target.windows ? '已更新并重启' : '已安装新版本',
        Phase.restored => '已恢复上一版本',
        Phase.repair => '无法自动恢复',
        null when prefetching => '正在后台检查并下载更新',
        null when prepared => '更新已下载并校验',
        null => switch (comparison) {
          1 => '发现新版本',
          0 => '已是最新正式版',
          -1 => '本机版本较新',
          _ => '当前版本',
        },
      };
  String get description =>
      failure?.detail ??
      switch (phase) {
        Phase.checking =>
          automatic ? '正在查询 GitHub 正式版，有合适的新版将自动下载。' : '本次只比较正式版本，不会下载或重启。',
        Phase.downloading => '下载完成后自动校验，当前连接不受影响。',
        Phase.verifying => '正在核对发布签名和文件完整性。',
        Phase.installing => '更新程序正在接管，请勿关闭 VEGA 或关机。',
        Phase.restarting => '正在启动 VEGA 并核对版本，无需手动打开。',
        Phase.system => 'APK 校验通过。请在 Android 系统界面确认，完成后点「打开」。',
        Phase.success =>
          target.windows
              ? '新版 VEGA 已启动。游戏没有重启。请重新连接游戏。'
              : '已核对本机版本。已记住遥测口令时将自动连接游戏。',
        Phase.restored => '新版未能正常启动。已恢复并核实旧版。',
        Phase.repair => '自动恢复未完成，请通过项目发布页修复安装。请勿删除本地数据或备份。',
        null when prepared =>
          target.windows
              ? '确认安装将断开本机遥测并重启 VEGA。选择「稍后」可继续使用当前版本。'
              : '点击「安装 APK」后还需在 Android 系统界面确认。选择「稍后」可继续使用当前版本。',
        null when prefetching => '仅下载并校验，不会自动安装。关闭此窗口不影响下载。',
        null => switch (target) {
          Target.unknown => '未识别受支持的 Windows x64 安装目录，只能检查版本。',
          Target.ios => 'iOS 自建端请使用对应版本的源码自行构建，不提供 IPA。',
          _ when manualOnly && found =>
            '请在官方发布页选择 ${target.windows ? target.label : 'Android APK'}，对照 SHA256SUMS 校验后手动升级。',
          _ when manualOnly && comparison == null =>
            '此版本只能检查更新，新版需手动安装。查询 GitHub 时不发送遥测、地址或口令。',
          _ =>
            comparison == null
                ? '点击后查询 GitHub 正式版，不发送遥测、地址或口令。'
                : comparison == 0
                ? '仅核对本机版本，其他屏请分别检查。'
                : comparison == -1
                ? '本机版本高于 GitHub 正式版，不会降级。'
                : '',
        },
      };

  Widget _hero() {
    final color = failure != null || phase == Phase.repair
        ? warn
        : phase == Phase.success || comparison == 0
        ? good
        : ice;
    final version = next ?? (found ? release!.version : widget.current);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: const BoxDecoration(
        image: DecorationImage(
          image: AssetImage('art/planet.webp'),
          fit: BoxFit.cover,
          alignment: Alignment.bottomCenter,
          colorFilter: ColorFilter.mode(Color(0xa706151d), BlendMode.srcOver),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(title, style: type(16, color)),
                ),
              ),
              logo(),
            ],
          ),
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (found) ...[
                Text('v${widget.current}', style: type(18, dim)),
                const Icon(Icons.arrow_forward, color: dim, size: 21),
              ],
              Text(
                'v$version',
                style: type(30, found ? ice : ink, FontWeight.bold),
              ),
            ],
          ),
          Text(
            found && release!.date.isNotEmpty
                ? '正式版 · ${release!.date} 发布'
                : next != null
                ? '目标版本 · ${target.label}'
                : phase == Phase.success
                ? '当前版本 · 已核对'
                : '本机版本 · ${target.label}',
            style: type(13, pale),
          ),
        ],
      ),
    );
  }

  List<Widget> _steps() {
    final index = [
      Phase.downloading,
      Phase.verifying,
      Phase.installing,
      Phase.restarting,
    ].indexOf(phase!);
    final names = target.windows
        ? ['下载', '校验', '安装', '重启']
        : ['下载', '校验', '系统确认'];
    String mb(int n) => '${(n / 1048576).toStringAsFixed(1)} MB';
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < names.length; i++)
            Expanded(
              child: Column(
                spacing: 6,
                children: [
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: i <= index ? ice : track,
                    child: Text(
                      i < index ? '✓' : '${i + 1}',
                      style: type(14, i <= index ? night : dim),
                    ),
                  ),
                  Text(names[i], style: type(13, i == index ? ink : dim)),
                ],
              ),
            ),
        ],
      ),
      if (phase == Phase.downloading)
        Text(
          total == null
              ? '已接收 $received 字节'
              : '${mb(received)} / ${mb(total!)}　${(100 * received / total!).floor()}%',
          style: type(15),
        ),
      LinearProgressIndicator(
        value: phase == Phase.downloading && total != null
            ? received / total!
            : null,
        backgroundColor: track,
        color: ice,
      ),
    ];
  }

  List<Widget> _body() => [
    if (phase == Phase.checking)
      const LinearProgressIndicator(color: ice, backgroundColor: track),
    if ([
      Phase.downloading,
      Phase.verifying,
      Phase.installing,
      Phase.restarting,
    ].contains(phase))
      ..._steps(),
    if (found) ...[
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('本次更新', style: type(17)),
          if (release!.notes.length > 2)
            TextButton(
              onPressed: () => setState(() => expanded = !expanded),
              child: Text(expanded ? '收起' : '全部 ${release!.notes.length} 条'),
            ),
        ],
      ),
      if (release!.notes.isEmpty) Text('此版本未提供更新说明。', style: type(14, dim)),
      for (final note in release!.notes.take(expanded ? 50 : 2))
        Text('◆  $note', style: type(15)),
    ],
    if (description.isNotEmpty) Text(description, style: type(15, dim)),
    if (failure != null)
      TextButton.icon(
        onPressed: openReleases,
        icon: const Icon(Icons.open_in_new),
        label: const Text('前往官方发布页'),
      ),
    if (showAddress || phase == Phase.repair || target == Target.ios && found)
      SelectableText(
        showAddress || phase == Phase.repair
            ? officialPage
            : '$project/tree/v${release!.version}',
        style: type(14, ice),
      ),
    if (widget.startup case final job? when canInstall && phase == null) ...[
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('启动时自动下载更新', style: type(15)),
        subtitle: Text(
          target.windows ? '仅此设备 · 安装前询问' : '仅限非计费网络 · 安装前询问',
          style: type(13, dim),
        ),
        value: job.startupEnabled,
        onChanged: job.savingPreference ? null : job.setStartupEnabled,
      ),
      if (job.startupNote case final note?) Text(note, style: type(14, warn)),
    ],
    if (canInstall &&
        !prepared &&
        !prefetching &&
        phase == null &&
        failure == null &&
        (release == null || found)) ...[
      const Divider(color: track, height: 1),
      Text(
        target.windows ? '只重启 VEGA，不重启电脑' : '由 Android 确认安装',
        style: type(15, warn),
      ),
      Text(
        target.windows
            ? '有新版时自动下载、校验并安装。安装时本机遥测会断开，游戏和其他设备继续运行。'
            : '下载并校验 APK 后由系统确认安装。完成后请点「打开」。',
        style: type(14, dim),
      ),
    ],
  ];

  List<Widget> _actions() {
    if (locked) return [];
    if (prefetching) {
      return [
        TextButton(
          onPressed: widget.startup!.stopStartup,
          child: const Text('取消下载'),
        ),
        FilledButton(onPressed: close, child: const Text('返回')),
      ];
    }
    if (prepared) {
      return [
        TextButton(onPressed: close, child: const Text('稍后')),
        FilledButton(
          onPressed: () => start(true),
          child: Text(target.windows ? '安装并重启 VEGA' : '安装 APK'),
        ),
      ];
    }
    if (cancellable) {
      return [
        TextButton(
          onPressed: cancel,
          child: Text(phase == Phase.checking ? '取消检查' : '取消更新'),
        ),
      ];
    }
    if (phase != null) {
      return [
        FilledButton(
          onPressed: close,
          child: Text(
            phase == Phase.repair
                ? '退出更新程序'
                : phase == Phase.success && target.windows
                ? '返回连接页'
                : '返回设置',
          ),
        ),
      ];
    }
    if (failure != null) {
      return [
        TextButton(onPressed: close, child: const Text('返回设置')),
        FilledButton(
          onPressed: remaining > 0 ? null : () => start(false),
          child: Text(remaining > 0 ? '${remaining}s 后重试' : '重新检查'),
        ),
      ];
    }
    if (!canInstall || release != null && !found) {
      return [
        TextButton(onPressed: close, child: const Text('返回')),
        if (manualOnly && found)
          FilledButton.icon(
            onPressed: openReleases,
            icon: const Icon(Icons.open_in_new),
            label: const Text('前往官方发布页'),
          )
        else
          FilledButton(
            onPressed: () => start(false),
            child: Text(release == null ? '检查更新' : '重新检查'),
          ),
      ];
    }
    return [
      TextButton(
        onPressed: found ? close : () => start(false),
        child: Text(found ? '稍后' : '仅检查'),
      ),
      FilledButton(
        onPressed: () => start(true),
        child: Text(
          !found
              ? '检查并更新'
              : target.windows
              ? '更新并重启 VEGA'
              : '下载并安装',
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !locked,
    onPopInvokedWithResult: (popped, _) {
      // Revoke consent at navigation, not after the reverse animation.
      if (popped && cancellable) {
        generation++;
        widget.cancel();
      }
    },
    child: Dialog(
      insetPadding: const EdgeInsets.all(10),
      backgroundColor: const Color(0xff101f26),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: track),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: const Color(0xff1a3039),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    if (!locked)
                      IconButton(
                        tooltip: '返回',
                        onPressed: close,
                        icon: const Icon(Icons.chevron_left),
                      ),
                    Expanded(child: Text('版本与更新', style: type(18))),
                    if (MediaQuery.sizeOf(context).width > 400)
                      Text(target.label, style: type(13, dim)),
                  ],
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                key: ValueKey((phase, found, failure)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _hero(),
                    Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: _body(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!locked) ...[
              const Divider(color: track, height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 6,
                  children: _actions(),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
