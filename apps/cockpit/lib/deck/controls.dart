part of '../deck.dart';

class _DeckToolbar extends StatelessWidget {
  const _DeckToolbar({
    super.key,
    required this.actionsCount,
    required this.label,
    required this.counts,
    required this.selected,
    required this.query,
    required this.controller,
    required this.phone,
    required this.showCount,
    required this.editing,
    required this.canEdit,
    required this.onCategory,
    required this.onQuery,
    required this.onClearQuery,
    required this.onEdit,
  });

  final int? actionsCount;
  final String label;
  final Map<String, int> counts;
  final String? selected, query;
  final TextEditingController controller;
  final bool phone, showCount, editing, canEdit;
  final ValueChanged<String?> onCategory;
  final ValueChanged<String> onQuery;
  final VoidCallback onClearQuery, onEdit;

  @override
  Widget build(BuildContext context) {
    final gap = phone ? 6.0 : 12.0;
    final textMax = phone ? 62.0 : 76.0;
    final category = PopupMenuButton<String>(
      key: const Key('deck-category'),
      tooltip: '按游戏分类',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      color: const Color(0xff102027),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (value) => onCategory(value.isEmpty ? null : value),
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          key: const Key('deck-cat-all'),
          value: '',
          height: 40,
          child: Text(
            '全部分类 · ${counts.values.fold(0, (a, b) => a + b)}',
            style: type(14, ink),
          ),
        ),
        for (final entry in counts.entries)
          PopupMenuItem<String>(
            key: Key('deck-cat-${entry.key}'),
            value: entry.key,
            height: 40,
            child: Text(
              '${_categoryLabel(entry.key)} · ${entry.value}',
              style: type(14, ink),
            ),
          ),
      ],
      child: Container(
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 12),
        decoration: BoxDecoration(
          color: _toolbarFill,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: textMax),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: type(15, ink)),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.expand_more, size: phone ? 16 : 18, color: ink),
          ],
        ),
      ),
    );

    final search = SizedBox(
      height: 44,
      child: TextField(
        key: const Key('deck-search'),
        controller: controller,
        onChanged: onQuery,
        style: type(15, ink),
        cursorColor: ice,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索动作或 ID',
          hintStyle: type(15, dim),
          hintMaxLines: 1,
          filled: true,
          fillColor: _toolbarFill,
          isDense: true,
          contentPadding: EdgeInsets.fromLTRB(
            phone ? 12 : 16,
            12,
            query == null || query!.isEmpty ? (phone ? 12 : 16) : 4,
            12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: const BorderSide(color: ice, width: 1.5),
          ),
          suffixIcon: query == null || query!.isEmpty
              ? null
              : IconButton(
                  key: const Key('deck-search-clear'),
                  tooltip: '清除搜索',
                  onPressed: onClearQuery,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  icon: const Icon(Icons.close, size: 18, color: dim),
                ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 36,
          ),
        ),
      ),
    );

    final edit = SizedBox(
      height: 44,
      child: TextButton(
        key: const Key('deck-edit'),
        onPressed: canEdit ? onEdit : null,
        style: TextButton.styleFrom(
          backgroundColor: editing ? const Color(0xff1e4143) : _toolbarFill,
          foregroundColor: editing ? ice : ink,
          disabledForegroundColor: dim,
          disabledBackgroundColor: _toolbarFill,
          padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 14),
          minimumSize: const Size(0, 44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        child: Text(
          editing ? '结束排序' : '调整顺序',
          style: type(15, editing ? ice : ink),
        ),
      ),
    );

    return SizedBox(
      height: 44,
      child: Row(
        children: [
          category,
          SizedBox(width: gap),
          Expanded(child: search),
          if (showCount) ...[
            SizedBox(width: gap),
            Text(
              actionsCount == null ? '—' : '$actionsCount 项',
              key: const Key('deck-count'),
              style: type(14, dim),
            ),
          ],
          SizedBox(width: gap),
          edit,
        ],
      ),
    );
  }
}

class _Pager extends StatelessWidget {
  const _Pager({
    required this.page,
    required this.pages,
    required this.onPrev,
    required this.onNext,
  });

  final int page, pages;
  final VoidCallback? onPrev, onNext;

  @override
  Widget build(BuildContext context) {
    Widget button(Key key, IconData icon, VoidCallback? onTap) => SizedBox(
      width: 44,
      height: 36,
      child: TextButton(
        key: key,
        onPressed: onTap,
        style: TextButton.styleFrom(
          backgroundColor: _toolbarFill,
          foregroundColor: ink,
          disabledForegroundColor: dim,
          disabledBackgroundColor: const Color(0xff172a31),
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        child: Icon(icon, size: 20),
      ),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        button(const Key('deck-prev'), Icons.chevron_left, onPrev),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            '${page + 1} / $pages 页',
            key: const Key('deck-page'),
            style: type(13, dim),
          ),
        ),
        button(const Key('deck-next'), Icons.chevron_right, onNext),
        const SizedBox(width: 2),
      ],
    );
  }
}

class _ReadonlyHint extends StatelessWidget {
  const _ReadonlyHint({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    height: 36,
    padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
    decoration: BoxDecoration(
      color: const Color(0xff12202c),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      children: [
        glyph('lock', 16, dim),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '只读浏览 · 当前连接不能发送游戏动作',
            style: type(13, dim),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );
}

typedef _HoldHandlers = ({
  void Function(DeckAction, Object, Offset?) start,
  void Function(DeckAction, PointerMoveEvent) move,
  void Function(DeckAction, Object) release,
  void Function(DeckAction, Object?) cancel,
  ValueChanged<DeckAction> confirm,
});

bool _activationKey(KeyEvent event) =>
    event.logicalKey == LogicalKeyboardKey.enter ||
    event.logicalKey == LogicalKeyboardKey.numpadEnter ||
    event.logicalKey == LogicalKeyboardKey.space;

class _DeckGrid extends StatelessWidget {
  const _DeckGrid({
    required this.items,
    required this.cols,
    required this.cardHeight,
    required this.gap,
    required this.positions,
    required this.model,
    required this.viewportHeight,
    required this.editing,
    required this.pick,
    required this.armedName,
    required this.interactive,
    required this.onTap,
    required this.hold,
  });

  final List<DeckAction> items;
  final int cols;
  final double cardHeight, gap, viewportHeight;
  final Map<String, int> positions;
  final ScreenModel model;
  final bool editing, interactive;
  final String? pick, armedName;
  final ValueChanged<DeckAction> onTap;
  final _HoldHandlers hold;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final width = (box.maxWidth - gap * (cols - 1)) / cols;
      final rows = (items.length / cols).ceil();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var r = 0; r < rows; r++)
            Padding(
              padding: EdgeInsets.only(bottom: r == rows - 1 ? 0 : gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var c = 0; c < cols; c++)
                    Padding(
                      padding: EdgeInsets.only(right: c == cols - 1 ? 0 : gap),
                      child: SizedBox(
                        width: width,
                        height: cardHeight,
                        child: r * cols + c < items.length
                            ? _ActionCard(
                                key: ValueKey(items[r * cols + c].name),
                                action: items[r * cols + c],
                                number:
                                    (positions[items[r * cols + c].name] ?? 0) +
                                    1,
                                viewportHeight: viewportHeight,
                                editing: editing,
                                picked: pick == items[r * cols + c].name,
                                armed: armedName == items[r * cols + c].name,
                                ready:
                                    model.deckState == 'ready' &&
                                    !model.pending,
                                interactive: interactive,
                                onTap: onTap,
                                hold: hold,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _ActionCard extends StatefulWidget {
  const _ActionCard({
    super.key,
    required this.action,
    required this.number,
    required this.viewportHeight,
    required this.editing,
    required this.picked,
    required this.armed,
    required this.ready,
    required this.interactive,
    required this.onTap,
    required this.hold,
  });

  final DeckAction action;
  final int number;
  final double viewportHeight;
  final bool editing, picked, armed, ready, interactive;
  final ValueChanged<DeckAction> onTap;
  final _HoldHandlers hold;

  @override
  State<_ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<_ActionCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final number = widget.number;
    final viewportHeight = widget.viewportHeight;
    final editing = widget.editing;
    final picked = widget.picked;
    final armed = widget.armed;
    final ready = widget.ready;
    final interactive = widget.interactive;
    final onTap = widget.onTap;
    final focused =
        _focused &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final protected = action.isProtected;
    final unknown = action.unknown;
    final live = action.active == true;
    final showHold = action.holdable && !protected && !editing;
    final compactHold = showHold && viewportHeight <= 850;
    final canTap = editing ? ready : ready && interactive && !protected;

    final Color border = armed || picked
        ? warn
        : focused
        ? ice
        : Colors.transparent;
    final Decoration decoration = protected
        ? BoxDecoration(
            color: _cardLocked,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2),
          )
        : BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: live
                  ? const [_cardTopLive, _cardBottomLive]
                  : const [_cardTop, _cardBottom],
              stops: const [0, .7],
            ),
            boxShadow: const [
              BoxShadow(color: Color(0xff03080c), offset: Offset(0, 3)),
            ],
          );

    final titleColor = protected ? dim : ink;
    final statusColor = editing
        ? (picked ? warn : dim)
        : protected
        ? dim
        : unknown
        ? warn
        : live
        ? _liveText
        : dim;
    final statusText = editing
        ? (picked ? '已选择' : '选中换位')
        : showHold && !unknown
        ? (action.active != null ? '轻触一次 · ${action.status}' : '轻触一次')
        : action.status;
    final iconColor = protected
        ? const Color(0xff829ba9)
        : live
        ? good
        : ice;

    final isHoldFace = showHold;
    final iconSize = isHoldFace ? 24.0 : 38.0;
    final titleSize = isHoldFace ? 16.0 : 18.0;
    final face = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: iconSize,
          height: iconSize,
          child: _ActionIcon(action: action, size: iconSize, color: iconColor),
        ),
        SizedBox(
          height: compactHold
              ? 4
              : isHoldFace
              ? 8
              : 10,
        ),
        SizedBox(
          height: isHoldFace ? 20 : 22,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              action.label,
              maxLines: 1,
              style: type(titleSize, titleColor).copyWith(letterSpacing: .6),
            ),
          ),
        ),
        SizedBox(
          height: compactHold
              ? 4
              : isHoldFace
              ? 6
              : 10,
        ),
        SizedBox(height: 16, child: fitted(statusText, 13, statusColor)),
      ],
    );

    final cardFace = Focus(
      canRequestFocus: canTap,
      onFocusChange: (value) {
        if (mounted && _focused != value) setState(() => _focused = value);
      },
      onKeyEvent: (node, event) {
        if (!_activationKey(event)) return KeyEventResult.ignored;
        if (event is KeyDownEvent && !event.synthesized) {
          if (canTap) onTap(action);
          return KeyEventResult.handled;
        }
        // KeyRepeatEvent and KeyUpEvent are consumed without sending again.
        return KeyEventResult.handled;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canTap ? () => onTap(action) : null,
        child: Semantics(
          button: true,
          enabled: canTap,
          selected: picked,
          label: editing
              ? '${action.label} · $statusText'
              : '${action.label} · $statusText · ${action.name}',
          child: Padding(
            padding: EdgeInsets.only(top: isHoldFace ? 0 : 6),
            child: Center(child: face),
          ),
        ),
      ),
    );

    return Semantics(
      container: true,
      child: Container(
        key: Key('deck-card-${action.name}'),
        decoration: decoration,
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned(
              top: 11,
              left: 18,
              child: Text(
                '${number < 10 ? '0' : ''}$number',
                style: type(12, dim),
              ),
            ),
            Positioned(
              top: 17,
              right: 19,
              child: Container(
                key: Key('deck-indicator-${action.name}'),
                width: protected ? 6 : 16,
                height: protected ? 6 : 5,
                decoration: BoxDecoration(
                  color: protected
                      ? _cardLockedDot
                      : live
                      ? good
                      : blue,
                  borderRadius: BorderRadius.circular(protected ? 3 : 2.5),
                ),
              ),
            ),
            Column(
              children: [
                Expanded(child: cardFace),
                if (showHold)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
                    child: SizedBox(
                      height: 48,
                      child: _HoldTarget(
                        action: action,
                        armed: armed,
                        enabled: interactive && ready && !picked,
                        hold: widget.hold,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.action,
    required this.size,
    required this.color,
  });

  final DeckAction action;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (action.icon == 'eject') {
      return SvgPicture.string(
        _ejectSvg,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        excludeFromSemantics: true,
      );
    }
    return glyph(action.icon, size, color);
  }
}

const _ejectSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" '
    'stroke="#ffffff" stroke-width="1.7" stroke-linecap="round" '
    'stroke-linejoin="round"><path d="M4 15v5h16v-5"/>'
    '<path d="M12 16V4m-5 5 5-5 5 5"/></svg>';

class _HoldTarget extends StatelessWidget {
  const _HoldTarget({
    required this.action,
    required this.armed,
    required this.enabled,
    required this.hold,
  });

  final DeckAction action;
  final bool armed, enabled;
  final _HoldHandlers hold;

  @override
  Widget build(BuildContext context) {
    final text = armed ? '松开发送' : '按住 0.8 秒';
    return Focus(
      canRequestFocus: enabled,
      onFocusChange: (focused) {
        if (!focused) hold.cancel(action, null);
      },
      onKeyEvent: (node, event) {
        if (!_activationKey(event)) return KeyEventResult.ignored;
        if (!enabled || event.synthesized || !node.hasPrimaryFocus) {
          hold.cancel(action, event.physicalKey);
        } else if (event is KeyDownEvent) {
          hold.start(action, event.physicalKey, null);
        } else if (event is KeyUpEvent) {
          hold.release(action, event.physicalKey);
        }
        return KeyEventResult.handled;
      },
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasPrimaryFocus;
          return Semantics(
            key: Key('deck-hold-${action.name}'),
            button: true,
            container: true,
            excludeSemantics: true,
            enabled: enabled,
            focused: focused,
            label: '${action.label} · 保持 0.8 秒',
            hint: armed ? '松开发送' : '激活后需确认，键盘按住回车或空格后松开发送',
            onTap: enabled ? () => hold.confirm(action) : null,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: enabled
                  ? (e) {
                      if ((e.buttons & kPrimaryButton) != 0) {
                        hold.start(action, e.pointer, e.position);
                      }
                    }
                  : null,
              onPointerMove: enabled ? (e) => hold.move(action, e) : null,
              onPointerUp: enabled
                  ? (e) => hold.release(action, e.pointer)
                  : null,
              onPointerCancel: enabled
                  ? (e) => hold.cancel(action, e.pointer)
                  : null,
              child: Opacity(
                opacity: enabled ? 1 : .55,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: armed ? const Color(0xff2a3b35) : _holdFill,
                    border: focused ? Border.all(color: ice, width: 2) : null,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: fitted(text, 14, armed ? warn : ice),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
