import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'pulse.dart';
import 'skyline.dart';
import 'wings.dart';

String _time(Object? value, {bool date = false}) {
  if (value is! int || value.abs() > 8640000000000000) return '—';
  final stamp = DateTime.fromMillisecondsSinceEpoch(value).toString();
  return stamp.substring(date ? 0 : 11, 19);
}

List<Json> _rows(Object? value) =>
    value is List ? value.whereType<Json>().toList() : const [];
String _height(Object? value) => value is num && value.abs() < 1000000
    ? reading(value, unit: ' m', digits: 1)
    : '—';

/// Only this keyed view holds the selected recording. Never feed a historical
/// frame into ScreenModel.receive, reminders or the game-action channel.
class ArchiveStation extends StatefulWidget {
  const ArchiveStation(this.model, {required this.remote, required super.key});
  final ScreenModel model;
  final bool remote;
  @override
  State<ArchiveStation> createState() => _ArchiveBoundary();
}

// Live header updates at telemetry rate. The archive only rebuilds on its
// own replies, cursor gestures and inherited layout changes.
class _ArchiveBoundary extends State<ArchiveStation> {
  late final body = _ArchiveBody(widget.model, widget.remote);
  @override
  Widget build(BuildContext context) => body;
}

class _ArchiveBody extends StatefulWidget {
  const _ArchiveBody(this.model, this.remote);
  final ScreenModel model;
  final bool remote;
  @override
  State<_ArchiveBody> createState() => _ArchiveState();
}

class _ArchiveState extends State<_ArchiveBody> {
  late final generation = widget.model.historyGeneration;
  bool get valid => mounted && generation == widget.model.historyGeneration;
  bool get manager => widget.model.history == 'manage';
  bool get permitted => manager || widget.model.history == 'view';
  Json data = const {};
  List<int> ids = const [];
  bool frozen = false,
      incident = false,
      table = false,
      list = false,
      more = false;
  bool loading = false, polling = false, recording = false, connected = false;
  int request = 0;
  int cursor = 0;
  int? plotPointer;
  ({bool frozen, int cursor})? beforeDrag;
  int? keep, saved;
  int total = 0;
  bool truncated = false;
  String? revision;
  String notice = '';
  final scroll = ScrollController();
  final selectedRow = GlobalKey();
  String error = '';
  bool readInterrupted = false;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    if (permitted) {
      unawaited(load('current'));
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!valid ||
            !TickerMode.valuesOf(context).enabled ||
            loading ||
            polling ||
            (error.isNotEmpty && !readInterrupted)) {
          return;
        }
        unawaited(load(frozen ? 'index' : 'current', const {}, true));
      });
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    scroll.dispose();
    super.dispose();
  }

  void reset() {
    plotPointer = null;
    beforeDrag = null;
    data = const {};
    saved = null;
    connected = more = frozen = incident = table = list = false;
  }

  void invalidateScope() {
    keep = null;
    revision = null;
    total = 0;
    truncated = false;
  }

  void updateIndex(Json info) {
    final nextIds = List<int>.from(info['ids'] as List);
    if (manager) {
      final nextTotal = info['total'];
      final nextTruncated = info['truncated'] == true;
      if (info['recording'] is! bool ||
          nextTotal is! int ||
          nextTotal < nextIds.length) {
        throw const LinkError('无法核对记录状态或清理范围，请刷新');
      }
      if (keep != null &&
          (info['revision'] != revision ||
              info['recording'] != recording ||
              nextTotal != total ||
              nextTruncated != truncated ||
              !listEquals(ids, nextIds))) {
        keep = null;
        notice = '目录或记录状态已变化，请重新确认清理范围。';
      }
      truncated = nextTruncated;
      revision = info['revision'] as String?;
      total = nextTotal;
    }
    ids = nextIds;
  }

  void cancelCleanup() {
    setState(() {
      keep = null;
      notice = '';
    });
    unawaited(load(frozen ? 'index' : 'current'));
  }

  void returnLive() {
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      reset();
      keep = null;
      notice = '';
    });
    unawaited(load('current'));
  }

  Future<void> load(
    String mode, [
    Json args = const {},
    bool refresh = false,
  ]) async {
    if (loading || !valid) return;
    final serial = ++request;
    if (refresh) {
      polling = true;
    } else {
      setState(() {
        loading = true;
        error = '';
      });
    }
    try {
      final reply = await widget.model.archive!({'mode': mode, ...args});
      if (!valid || serial != request) return;
      // Another screen can start or stop after `current`. The consequences
      // shown for a cleanup must come from the same index as its revision.
      var status = reply;
      if (mode == 'current' && (manager || list)) {
        status = await widget.model.archive!({'mode': 'index'});
        if (!valid || serial != request) return;
        updateIndex(status);
      } else if (mode == 'index') {
        updateIndex(status);
      }
      readInterrupted = false;
      error = '';
      if (status['recording'] is bool) recording = status['recording'];
      if (status['connected'] is bool) connected = status['connected'];
      if (mode == 'index' && saved != null && !ids.contains(saved)) {
        reset();
        error = '存档已被移除，请刷新';
      }
      if (mode == 'open' || mode == 'current' && !frozen) {
        beforeDrag = null;
        data = reply;
        if (mode == 'open') {
          saved = args['id'];
          frozen = true;
          more = incident = table = list = false;
        }
        cursor = math.max(0, _rows(data['history']).length - 1);
      }
      if (mode == 'trim') {
        reset();
        notice = '清理完成 · 已停止记录';
      }
      if (mode == 'start' || mode == 'stop' || mode == 'trim') {
        invalidateScope();
        ids = const [];
        list = false;
        if (mode != 'trim') notice = '';
      }
    } catch (e) {
      if (!valid || serial != request) return;
      notice = keep == null ? '' : '无法核对清理范围，请重新确认。';
      invalidateScope();
      readInterrupted = refresh;
      if (refresh) {
        // Never present a missed live read as current. A deliberately frozen
        // replay stays labelled until the grant changes or its owner leaves.
        if (!frozen) {
          data = const {};
          connected = false;
        }
        ids = const [];
        error = '读取中断 · 正在重新获取历史状态';
      } else {
        reset();
        ids = const [];
        error = e is LinkError ? e.reason : '记录请求未获确认 · 请刷新核对，不会重试操作';
      }
    } finally {
      if (refresh) polling = false;
      if (valid && serial == request) setState(() => loading = false);
    }
  }

  Widget button(
    String text,
    VoidCallback? action, {
    bool primary = false,
    bool destructive = false,
  }) => primary
      ? FilledButton(onPressed: action, child: Text(text))
      : TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            foregroundColor: destructive ? danger : ice,
          ),
          onPressed: action,
          child: Text(text),
        );
  Widget note(String text, [Color color = dim]) =>
      Text(text, style: type(14, color));
  Widget column(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: children,
  );
  Widget line(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      spacing: 8,
      children: [
        Expanded(flex: 4, child: note(label)),
        Expanded(
          flex: 6,
          child: Text(value, style: type(16), textAlign: TextAlign.end),
        ),
      ],
    ),
  );
  Widget locked() {
    final access = widget.model.history;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 64),
      child: Column(
        spacing: 16,
        children: [
          glyph('lock', 36),
          Text('黑匣子 · 需要历史权限', style: type(21)),
          note(switch (access) {
            'requested' => '已申请 · 请在电脑「我的设备」核对本屏。其他工作站仍可使用。',
            'denied' => '本次历史申请未通过。需要查看时可重新申请。',
            'revoked' => '本次历史访问已结束。若需再次查看，请重新申请。',
            'locked' => '配对和手动操控不含历史权限。请在电脑「我的设备」中单独允许本屏。',
            _ => '历史通道未连接 · 请核对主机与显示端版本，重新连接。',
          }),
          if (error.isNotEmpty) note(error, warn),
          if (const {'locked', 'denied', 'revoked'}.contains(access))
            button(
              access == 'locked' ? '申请查看历史' : '重新申请',
              loading ? null : () => load('request'),
              primary: true,
            ),
        ],
      ),
    );
  }

  List<Widget> controls() => [
    Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          error.isNotEmpty
              ? '记录状态待核对'
              : recording
              ? '●  主机正在记录'
              : '未在记录',
          style: type(16, recording ? good : dim),
        ),
        button(
          list ? '收起存档' : '查看存档',
          loading || keep != null
              ? null
              : () {
                  setState(() => list = !list);
                  if (list) unawaited(load('index'));
                },
        ),
        if (manager) ...[
          button(
            recording ? '停止记录' : '开始记录',
            loading ||
                    keep != null ||
                    error.isNotEmpty ||
                    !connected && !recording
                ? null
                : () => load(recording ? 'stop' : 'start'),
            primary: true,
          ),
          button(
            '保留最近 3 条',
            loading ||
                    keep != null ||
                    revision == null ||
                    truncated ||
                    ids.length <= 3
                ? null
                : () => setState(() {
                    notice = '';
                    keep = 3;
                  }),
          ),
          button(
            '清空记录',
            loading || keep != null || revision == null || total == 0
                ? null
                : () => setState(() {
                    notice = '';
                    keep = 0;
                  }),
            destructive: true,
          ),
        ] else
          note('仅查看 · 管理需电脑另行授权'),
      ],
    ),
    note('Windows 本机最多保留 10 条 · 开始时含本次已有缓冲，每条保留最近 61 个样点、事故片段和 100 个事件。'),
    if (truncated) note('航程超过目录显示上限，为避免误删，已禁用部分清理。', warn),
    if (manager && revision != null && ids.length <= 3)
      note('当前 ${ids.length} 条可见航程 · 至少 4 条才需要保留最近 3 条'),
    if (notice.isNotEmpty) note(notice, warn),
    if (keep != null) ...[
      note(
        keep == 0
            ? '${recording ? '停止记录并' : ''}永久删除全部 $total 条，保留 0 条？含 ${ids.length} 条可见航程和 ${total - ids.length} 条未列出记录（含旧版模拟记录），无法撤销。'
            : '${recording ? '停止记录并' : ''}保留 3 条可见航程，删除 ${ids.length - 3} 条较早航程？未列出记录不变，无法撤销。',
        danger,
      ),
      Wrap(
        spacing: 12,
        children: [
          button('取消', cancelCleanup),
          button(
            recording ? '停止记录并删除' : '确认删除',
            loading
                ? null
                : () {
                    if (keep == null || revision == null) return;
                    final scope = {
                      'keep': keep,
                      'confirmed': true,
                      'revision': revision,
                    };
                    keep = null;
                    unawaited(load('trim', scope));
                  },
            destructive: true,
          ),
        ],
      ),
    ],
    if (error.isNotEmpty)
      Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [note(error, warn), button('刷新', () => load('current'))],
      ),
    if (list && error.isEmpty) ...[
      if (ids.isEmpty)
        note(
          loading
              ? '正在读取目录'
              : manager
              ? '暂无可见航程 · 在连接后选择开始记录'
              : '暂无存档 · 请在电脑或已获管理权限的设备上开始记录。',
        ),
      for (final (i, id) in ids.indexed)
        Row(
          children: [
            Expanded(child: note(_time(id, date: true))),
            button(
              '回放 ${i + 1}',
              loading || keep != null ? null : () => load('open', {'id': id}),
            ),
          ],
        ),
    ],
  ];

  Widget replayBar(Json? point) => Material(
    color: const Color(0xff30241d),
    borderRadius: BorderRadius.circular(14),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        spacing: 10,
        children: [
          const Icon(Icons.history, color: warn),
          Expanded(
            child: Wrap(
              spacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(incident ? '历史回放 · 事故' : '历史回放', style: type(18, warn)),
                Text('样点 ${_time(point?['time'])}', style: type(15)),
              ],
            ),
          ),
          button('返回实时', loading ? null : returnLive, primary: true),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!permitted) return SingleChildScrollView(child: locked());
    final width = MediaQuery.sizeOf(context).width;
    final w = Wings(
      widget.model,
      remote: widget.remote,
      compact: true,
      phone: width <= 680,
    );
    final points = _rows(data[incident ? 'incident' : 'history']);
    void seek(int i) => setState(() {
      frozen = true;
      cursor = i;
    });
    final replay = column([
      w.cap('log', saved == null ? '本次会话' : '建档 · ${_time(saved, date: true)}'),
      if (frozen)
        note('仅检查样点 · 不触发动作或播报。顶栏告警仍为实时。', warn)
      else
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(connected ? '实时采样' : '暂无实时数据', style: type(22)),
            if (points.isNotEmpty)
              button('冻结回放', () => seek(points.length - 1), primary: true),
          ],
        ),
      if (points.isNotEmpty) ...[
        // Flutter reports an accepted horizontal drag as ended even on
        // PointerCancel. Keep its origin until the physical release instead.
        Listener(
          onPointerDown: (e) => plotPointer ??= e.pointer,
          onPointerUp: (e) {
            if (e.pointer != plotPointer) return;
            plotPointer = null;
            beforeDrag = null;
          },
          onPointerCancel: (e) {
            if (e.pointer != plotPointer) return;
            plotPointer = null;
            final prior = beforeDrag;
            if (prior == null || !valid) return;
            setState(() {
              beforeDrag = null;
              frozen = prior.frozen;
              cursor = prior.cursor;
            });
          },
          child: _SpeedPlot(
            points,
            cursor,
            seek,
            onDragStart: () => beforeDrag = (frozen: frozen, cursor: cursor),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 10,
          children: [
            button(
              table ? '收起样本' : '样本表',
              () => setState(() {
                table = !table;
                if (table) frozen = true;
              }),
            ),
            if (_rows(data['incident']).isNotEmpty)
              button(
                incident ? '常规片段' : '事故片段',
                () => setState(() {
                  frozen = true;
                  beforeDrag = null;
                  incident = !incident;
                  cursor = math.max(
                    0,
                    _rows(data[incident ? 'incident' : 'history']).length - 1,
                  );
                }),
              ),
            if (frozen) button('回到末帧', () => seek(points.length - 1)),
          ],
        ),
        if (table) ...[
          for (final (i, p) in points.indexed) ...[
            TextButton(
              key: i == cursor ? selectedRow : null,
              onPressed: () {
                seek(i);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  final row = selectedRow.currentContext;
                  if (valid && row != null) {
                    Scrollable.ensureVisible(row, alignment: 0.08);
                  }
                });
              },
              child: Text(
                '${i == cursor ? '› ' : ''}${_time(p['time'])}　${reading(p['speed'], unit: ' m/s')}　${p['break'] == true ? '段首' : ''}',
              ),
            ),
            if (i == cursor) ...details(p),
          ],
        ] else
          ...details(points[cursor]),
      ] else
        note('暂无采样 · 连接后等待有效帧，或查看电脑存档。'),
    ]);
    final summary = column([
      ...events(w),
      w.cap('flight', '航程统计', null, '会话累计'),
      ...stats(data['stats'] as Json? ?? const {}),
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (frozen)
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: replayBar(points.isEmpty ? null : points[cursor]),
          ),
        Expanded(
          child: SingleChildScrollView(
            controller: scroll,
            padding: const EdgeInsets.only(top: 10, bottom: 24),
            child: column([
              ...controls(),
              if (width >= 820)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: width * .045,
                  children: [
                    Expanded(flex: 6, child: replay),
                    Expanded(flex: 5, child: summary),
                  ],
                )
              else ...[
                replay,
                summary,
              ],
            ]),
          ),
        ),
      ],
    );
  }

  List<Widget> details(Json p) {
    final alarms = (p['alarms'] as List?)?.whereType<String>().join(' · ');
    final faces = _rows(p['faces']);
    return [
      if (p['break'] == true) note('航段起点 · 不跨断点连线'),
      line('雷达高度 / 海拔', '${_height(p['radar'])} / ${_height(p['altitude'])}'),
      line(
        '垂直速度 / 过载',
        '${reading(p['vertical'], digits: 1, unit: ' m/s')} / ${reading(p['g'], digits: 1, unit: ' G')}',
      ),
      line(
        '起落架 / 接地',
        '${switch (p['gear']) {
          1 => '收起',
          2 => '放下中',
          3 => '已放下',
          4 => '收起中',
          _ => '—',
        }} / ${switch (p['landed']) {
          true => '已接地',
          false => '未接地',
          _ => '—',
        }}',
      ),
      line(
        '护盾 / 舰体',
        '${reading(p['shield'], unit: '%')} / ${reading(p['hull'], unit: '%')}',
      ),
      if (faces.isNotEmpty)
        line(
          '分区盾',
          faces
              .map(
                (v) => '${v['name'] ?? '—'} ${reading(v['value'], unit: '%')}',
              )
              .join('　'),
        ),
      line('心率', reading(p['heart'], unit: ' BPM')),
      line('样点告警', alarms == null || alarms.isEmpty ? '—' : alarms),
    ];
  }

  List<Widget> events(Wings wings) {
    final log = _rows(data['log']);
    return [
      wings.cap(
        'clock',
        saved != null
            ? '存档事件'
            : frozen
            ? '已冻结事件'
            : '事件时间轴',
        null,
        '新 → 旧',
      ),
      if (log.isEmpty) note('暂无事件'),
      for (final e in log.take(more ? 100 : 4))
        Wrap(
          spacing: 10,
          children: [
            note(_time(e['time'])),
            note('${e['kind']}', ice),
            Text('${e['text']}', style: type(15)),
          ],
        ),
      if (log.length > 4)
        button(
          more ? '收起事件' : '全部 ${log.length} 条事件',
          () => setState(() => more = !more),
        ),
      if ((data['dropped'] ?? 0) > 0) note('较早的 ${data['dropped']} 条事件已移出'),
    ];
  }

  List<Widget> stats(Json s) {
    final legs = _rows(s['legs']);
    return [
      line('有效连接 / 驾驶', '${clock(s['online'])} / ${clock(s['flight'])}'),
      line(
        '积分航程',
        reading(
          finite(s['distance']) == null ? null : s['distance'] / 1000,
          unit: ' km',
          digits: 2,
        ),
      ),
      line(
        '最快 / 峰值',
        '${reading(s['maxSpeed'], unit: ' m/s')} / ${reading(s['peak'], unit: ' G', digits: 1)}',
      ),
      line(
        '氢 / 量子消耗',
        '${reading(s['hydrogen'], digits: 2)} / ${reading(s['quantum'], digits: 2)} 百分点',
      ),
      line('导弹告警', reading(s['missiles'])),
      line('诱饵弹 / 噪声场消耗', '${reading(s['decoy'])} / ${reading(s['noise'])}'),
      line('UEC 变化', widget.remote ? '未共享' : s['uec']?.toString() ?? '—'),
      note('航程、时长与消耗为连续样点推算；— 表示缺少数据。'),
      if (legs.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('最近航段 · 起始 / 驾驶时长'),
          children: [
            for (final leg in legs)
              line(_time(leg['time']), clock(leg['seconds'])),
          ],
        ),
    ];
  }
}

class _SpeedPlot extends StatelessWidget {
  const _SpeedPlot(
    this.rows,
    this.index,
    this.seek, {
    required this.onDragStart,
  });
  final VoidCallback onDragStart;
  final List<Json> rows;
  final int index;
  final ValueChanged<int> seek;
  @override
  Widget build(BuildContext context) {
    final speeds = rows.map((p) => finite(p['speed'])).toList();
    final breaks = <int>{};
    bool ordered = true;
    for (int i = 1; i < rows.length; i++) {
      final from = rows[i - 1]['time'], to = rows[i]['time'];
      if (from is! int || to is! int || to <= from) ordered = false;
      if (rows[i]['break'] == true ||
          from is! int ||
          to is! int ||
          to <= from ||
          to - from > 2000) {
        breaks.add(i);
      }
    }
    final high = speeds
        .whereType<double>()
        .fold<double>(1, math.max)
        .ceilToDouble();
    String speed(int i) => reading(speeds[i], unit: ' m/s');
    String label(int i) => '${_time(rows[i]['time'])} · ${speed(i)}';
    final at = rows[index]['time'], end = rows.last['time'];
    final age =
        ordered &&
            at is int &&
            end is int &&
            end >= at &&
            end <= 8640000000000000 &&
            at > 0
        ? (end - at) / 1000
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(speed(index), style: type(30)),
            Text(
              '样点 ${_time(at)}　${index + 1} / ${rows.length}',
              style: type(16),
            ),
          ],
        ),
        if (age != null)
          Text('距末帧 ${reading(age, digits: 1)} 秒', style: type(13, dim)),
        if (speeds.any((n) => n != null))
          Row(
            spacing: 10,
            children: [
              SizedBox(
                height: 116,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(reading(high), style: type(12, dim)),
                    Text('0', style: type(12, dim)),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (_, box) {
                    void set(double x) => seek(
                      (x.clamp(0, box.maxWidth) /
                              box.maxWidth *
                              (rows.length - 1))
                          .round(),
                    );
                    return Semantics(
                      label: '速度 m/s，按样点从旧到新',
                      value: label(index),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // Wait until the gesture wins against vertical scrolling.
                        onTapUp: (e) => set(e.localPosition.dx),
                        onHorizontalDragStart: (e) {
                          onDragStart();
                          set(e.localPosition.dx);
                        },
                        onHorizontalDragUpdate: (e) => set(e.localPosition.dx),
                        child: SizedBox(
                          height: 116,
                          child: CustomPaint(
                            painter: SamplePlot(
                              speeds,
                              index,
                              0,
                              high,
                              breaks: breaks,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        Text('速度 m/s · 从旧到新，按样点拖动', style: type(13, dim)),
        if (rows.length > 1)
          Slider(
            value: index.toDouble(),
            max: rows.length - 1.0,
            divisions: rows.length - 1,
            onChanged: (v) => seek(v.round()),
            semanticFormatterCallback: (v) => label(v.round()),
          ),
      ],
    );
  }
}
