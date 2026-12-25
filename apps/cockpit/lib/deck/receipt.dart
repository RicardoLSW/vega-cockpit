part of '../deck.dart';

class _Receipt extends StatelessWidget {
  const _Receipt(this.model, {required this.failed});
  final ScreenModel model;
  final bool failed;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 12,
        children: [
          if (failed)
            Text(
              '布局未保存 · 仅本次生效',
              key: const Key('deck-order-error'),
              style: type(13, warn),
            ),
          if (model.actionDescription case final subject?) ...[
            Text(
              subject,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type(13, ice),
            ),
            Text(
              model.receipt,
              key: const Key('deck-receipt-title'),
              style: type(14),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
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
