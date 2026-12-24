part of '../deck.dart';

class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({
    super.key,
    required this.model,
    required this.editing,
    required this.motion,
    required this.compact,
    this.sticky = false,
    this.announce = true,
  });

  final ScreenModel model;
  final bool editing, motion, compact, sticky, announce;

  @override
  Widget build(BuildContext context) {
    final pending = model.pending && !editing;
    final title = editing
        ? '依次点两键互换'
        : pending
        ? '处理中'
        : model.receipt.isNotEmpty
        ? model.receipt
        : '等待手动操作';
    final subject = editing ? null : model.actionDescription;
    final note = editing ? '只改本船布局，不触发动作。' : '回执不代表状态改变 · 不自动重试';
    final indicator = pending
        ? (motion
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: ice,
                    backgroundColor: track,
                  ),
                )
              : Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: ice, width: 2),
                  ),
                ))
        : null;
    return Semantics(
      key: Key(sticky ? 'deck-sticky-receipt' : 'deck-receipt'),
      container: true,
      excludeSemantics: true,
      liveRegion: announce && subject != null,
      label: subject == null ? '$title。$note' : '$subject，$title',
      child: Container(
        constraints: BoxConstraints(
          minHeight: compact ? _compactReceiptHeight : 76,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 14,
          vertical: compact ? 8 : 14,
        ),
        decoration: BoxDecoration(
          color: _plate,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (subject != null) ...[
              Text(
                subject,
                style: type(13, ice),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              SizedBox(height: compact ? 3 : 6),
            ],
            Row(
              children: [
                if (indicator != null) ...[indicator, const SizedBox(width: 8)],
                Expanded(
                  child: Text(
                    title,
                    key: sticky ? null : const Key('deck-receipt-title'),
                    style: type(compact ? 15 : 16, ink),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (subject == null) ...[
              SizedBox(height: compact ? 3 : 6),
              Text(note, style: type(13, dim)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.model,
    required this.remote,
    required this.receipt,
    required this.rows,
    required this.lastAction,
  });

  final ScreenModel model;
  final bool remote;
  final Widget receipt;
  final List<DeckAction> rows;
  final String? lastAction;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Cap(icon: 'deck', label: '动作回执', trailing: remote ? '远端' : '本机'),
      const SizedBox(height: 18),
      receipt,
      const SizedBox(height: 16),
      const _Cap(icon: 'flight', label: '遥测反馈', trailing: 'LIVE'),
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Text('尚无对应遥测', style: type(13, dim)),
        )
      else
        for (final row in rows)
          SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    row.feedbackLabel ?? row.label,
                    style: type(15, row.name == lastAction ? ice : dim),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        row.feedbackText ?? '—',
                        style: type(15, row.name == lastAction ? ice : ink),
                        maxLines: 1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      const SizedBox(height: 12),
      Text(
        '只显示游戏返回的动作。若游戏拒绝操作，请检查 '
        'Game Telemetry Actions 和当前座位。',
        style: type(13, dim).copyWith(height: 1.55),
      ),
    ],
  );
}

class _Cap extends StatelessWidget {
  const _Cap({required this.icon, required this.label, required this.trailing});

  final String icon, label, trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 38,
    child: Stack(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              glyph(icon, 20, ice),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: type(16, ink).copyWith(letterSpacing: .7),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(trailing, style: type(12, dim).copyWith(letterSpacing: .8)),
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(height: 1, color: _line),
        ),
        Positioned(
          left: 0,
          bottom: 0,
          child: Container(width: 24, height: 2, color: ice),
        ),
      ],
    ),
  );
}

class _Blank extends StatelessWidget {
  const _Blank({
    required this.icon,
    required this.title,
    required this.detail,
    this.action,
  });

  final String icon, title, detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        glyph(icon, 34, dim),
        const SizedBox(height: 14),
        Text(
          title,
          style: type(19, ink),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
        Text(detail, style: type(14, dim), textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    ),
  );
}

class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({
    required this.model,
    required this.action,
    required this.hold,
    required this.revision,
    required this.token,
  });

  final ScreenModel model;
  final DeckAction action;
  final int hold, revision;
  final String token;

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_onModel);
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    super.dispose();
  }

  bool get _stillValid {
    final m = widget.model;
    return m.deckRevision == widget.revision &&
        m.deckState == 'ready' &&
        !m.pending &&
        _stateToken(m) == widget.token;
  }

  void _onModel() {
    if (!_closing && mounted && !_stillValid) _dismiss();
  }

  void _dismiss() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop(false);
  }

  void _confirm() {
    if (_closing) return;
    if (!_stillValid) {
      _dismiss();
      return;
    }
    _closing = true;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    return Dialog(
      key: const Key('deck-confirm'),
      backgroundColor: const Color(0xff102027),
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  glyph('warn', 24, warn),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      action.unknown ? '核对未知动作' : '确认保持操作',
                      style: type(20, ink).copyWith(letterSpacing: .5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                action.unknown
                    ? '该动作不在内置名称清单中。发送前请核对原始 ID、分类与保持方式。'
                    : '确认后将发送一次「${action.label}」保持操作。',
                style: type(14, dim).copyWith(height: 1.6),
              ),
              const SizedBox(height: 18),
              _ConfirmRow(label: '动作 ID', value: action.name, strong: true),
              _ConfirmRow(label: '分类', value: action.category),
              _ConfirmRow(
                label: '方式',
                value: widget.hold == _holdValue ? '保持 0.8 秒' : '单次',
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('deck-confirm-cancel'),
                    onPressed: _dismiss,
                    style: TextButton.styleFrom(
                      foregroundColor: ink,
                      backgroundColor: _toolbarFill,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      minimumSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                      ),
                    ),
                    child: Text('取消', style: type(14, ink)),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    key: const Key('deck-confirm-send'),
                    onPressed: _confirm,
                    style: FilledButton.styleFrom(
                      backgroundColor: ice,
                      foregroundColor: night,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      minimumSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                      ),
                    ),
                    child: Text('发送动作', style: type(14, night)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConfirmRow extends StatelessWidget {
  const _ConfirmRow({
    required this.label,
    required this.value,
    this.strong = false,
  });

  final String label, value;
  final bool strong;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: _line)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 72, child: Text(label, style: type(13, dim))),
        Expanded(child: Text(value, style: type(15, strong ? ice : ink))),
      ],
    ),
  );
}
