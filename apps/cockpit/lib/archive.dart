import 'dart:async';
import 'dart:math' as math;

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
  int? keep, saved;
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
            keep != null ||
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
    super.dispose();
  }

  void reset() {
    data = const {};
    saved = null;
    connected = more = frozen = incident = table = list = false;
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
      // Refresh the directory only while visible. Do not let an older poll
      // replace an explicitly selected record or supersede a write reply.
      if (refresh && mode == 'current' && list) {
        final index = await widget.model.archive!({'mode': 'index'});
        if (!valid || serial != request) return;
        if (list) ids = (index['ids'] as List).whereType<int>().toList();
      }
      readInterrupted = false;
      error = '';
      if (reply['recording'] is bool) recording = reply['recording'];
      if (reply['connected'] is bool) connected = reply['connected'];
      if (reply['ids'] case final List index) {
        ids = index.whereType<int>().toList();
        if (saved != null && !ids.contains(saved)) {
          reset();
          error = '存档已被移除，请刷新';
        }
      }
      if (mode == 'open' || mode == 'current' && !frozen) {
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
        ids = const [];
      }
      if (mode == 'start' || mode == 'stop') list = false;
    } catch (e) {
      if (!valid || serial != request) return;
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
            'requested' => '已申请 · 请在电脑「我的设备」核对本屏，单独允许查看或管理。',
            'locked' => '配对和手动操控不含历史权限。请在电脑「我的设备」中单独允许本屏。',
            _ => '历史通道未连接 · 请核对主机与显示端版本，重新连接。',
          }),
          if (error.isNotEmpty) note(error, warn),
          if (access == 'locked')
            button(
              '申请查看历史',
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
              ? '●  记录中'
              : '未在记录',
          style: type(16, recording ? good : dim),
        ),
        button(
          list ? '收起存档' : '查看存档',
          loading
              ? null
              : () {
                  setState(() => list = !list);
                  if (list) unawaited(load('index'));
                },
        ),
        if (manager) ...[
          button(
            recording ? '停止记录' : '开始记录',
            loading || error.isNotEmpty || !connected && !recording
                ? null
                : () => load(recording ? 'stop' : 'start'),
            primary: true,
          ),
          button('保留最近 3 条', loading ? null : () => setState(() => keep = 3)),
          button(
            '清空记录',
            loading ? null : () => setState(() => keep = 0),
            destructive: true,
          ),
        ] else
          note('仅查看 · 管理需电脑另行授权'),
      ],
    ),
    note('Windows 本机最多保留 10 条 · 开始时含本次已有缓冲，每条保留最近 61 个样点、事故片段和 100 个事件。'),
    if (keep != null) ...[
      note(
        '停止记录并永久删除${keep == 0 ? '全部存档' : '最近 3 条以外的存档'}？包括旧版记录，无法撤销。',
        danger,
      ),
      Wrap(
        spacing: 12,
        children: [
          button('取消', () => setState(() => keep = null)),
          button('确认删除', () {
            final n = keep;
            keep = null;
            unawaited(load('trim', {'keep': n, 'confirmed': true}));
          }, destructive: true),
        ],
      ),
    ],
    if (error.isNotEmpty)
      Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [note(error, warn), button('刷新', () => load('current'))],
      ),
    if (list) ...[
      if (ids.isEmpty) note(loading ? '正在读取目录' : '暂无存档 · 在连接后选择开始记录'),
      for (final (i, id) in ids.indexed)
        Row(
          children: [
            Expanded(child: note(_time(id, date: true))),
            button(
              '回放 ${i + 1}',
              loading ? null : () => load('open', {'id': id}),
            ),
          ],
        ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    if (!permitted) return locked();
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
      w.cap('log', saved == null ? '本次会话' : '存档 · ${_time(saved, date: true)}'),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                frozen ? Icons.history : Icons.timeline,
                color: frozen ? warn : ice,
              ),
              const SizedBox(width: 8),
              Text(
                frozen
                    ? '历史回放${incident ? ' · 事故' : ''}'
                    : connected
                    ? '实时采样'
                    : '暂无实时数据',
                style: type(22, frozen ? warn : ink),
              ),
            ],
          ),
          if (frozen)
            button(
              '返回实时',
              loading
                  ? null
                  : () {
                      setState(reset);
                      unawaited(load('current'));
                    },
              primary: true,
            )
          else if (points.isNotEmpty)
            button('冻结回放', () => seek(points.length - 1), primary: true),
        ],
      ),
      if (frozen) note('仅检查样点 · 不触发动作或播报。顶栏告警仍为实时。', warn),
      if (points.isNotEmpty) ...[
        _SpeedPlot(points, cursor, seek),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 10,
          children: [
            button(
              table ? '收起样本' : '样本表',
              () => setState(() => table = !table),
            ),
            if (_rows(data['incident']).isNotEmpty)
              button(
                incident ? '常规片段' : '事故片段',
                () => setState(() {
                  frozen = true;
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
        if (table)
          for (final (i, p) in points.indexed)
            TextButton(
              onPressed: () => seek(i),
              child: Text(
                '${i == cursor ? '› ' : ''}${_time(p['time'])}　${reading(p['speed'], unit: ' m/s')}　${p['break'] == true ? '段首' : ''}',
              ),
            ),
        ...details(points[cursor]),
      ] else
        note('暂无采样 · 连接后等待有效帧，或查看电脑存档。'),
    ]);
    final summary = column([
      ...events(w),
      w.cap('flight', '航程统计', null, '会话累计'),
      ...stats(data['stats'] as Json? ?? const {}),
    ]);
    return Padding(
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
      wings.cap('clock', '事件时间轴', null, '新 → 旧'),
      if (log.isEmpty) note('暂无事件'),
      for (final e in log.take(more ? 100 : 4))
        Row(
          spacing: 10,
          children: [
            note(_time(e['time'])),
            note('${e['kind']}', ice),
            Expanded(child: Text('${e['text']}', style: type(15))),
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
  const _SpeedPlot(this.rows, this.index, this.seek);
  final List<Json> rows;
  final int index;
  final ValueChanged<int> seek;
  @override
  Widget build(BuildContext context) {
    final speeds = rows.map((p) => finite(p['speed'])).toList();
    final breaks = <int>{};
    for (int i = 1; i < rows.length; i++) {
      final from = rows[i - 1]['time'], to = rows[i]['time'];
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(speed(index), style: type(30)),
            Text(
              '${_time(rows[index]['time'])}　${index + 1} / ${rows.length}',
              style: type(16),
            ),
          ],
        ),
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
                        onTapDown: (e) => set(e.localPosition.dx),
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
