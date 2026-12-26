part of '../deck.dart';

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

class _DockKey extends StatelessWidget {
  const _DockKey({
    super.key,
    required this.action,
    required this.name,
    required this.label,
    required this.enabled,
    required this.armed,
    required this.tap,
    required this.hold,
  });
  final DeckAction? action;
  final String name, label;
  final bool enabled, armed;
  final ValueChanged<DeckAction> tap;
  final _HoldHandlers hold;

  @override
  Widget build(BuildContext context) {
    final a = action;
    final live = a?.active == true;
    final status = a == null
        ? '不可用'
        : a.holdable && a.known && a.active == null
        ? '点按一次'
        : a.status;
    final color = !enabled
        ? dim
        : live
        ? good
        : ice;
    return Material(
      color: live ? const Color(0xff103337) : _plate,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: armed
              ? warn
              : live
              ? const Color(0xff297269)
              : _line,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: '$label · $name',
              child: TextButton(
                key: Key('deck-card-$name'),
                onPressed: enabled && a != null ? () => tap(a) : null,
                style:
                    TextButton.styleFrom(
                      minimumSize: const Size(48, 60),
                      padding: EdgeInsets.symmetric(
                        horizontal: a?.holdable == true ? 2 : 5,
                      ),
                      shape: const RoundedRectangleBorder(),
                      foregroundColor: ice,
                    ).copyWith(
                      side: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.focused)
                            ? const BorderSide(color: ice, width: 2)
                            : BorderSide.none,
                      ),
                    ),
                child: LayoutBuilder(
                  builder: (context, box) => Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 8,
                    children: [
                      if (box.maxWidth >= 92 && label.length <= 4 ||
                          box.maxWidth >= 125)
                        glyph(a?.icon ?? 'lock', 22, color),
                      Flexible(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 3,
                          children: [
                            if (label.length <= 6)
                              fitted(label, 15, enabled ? ink : dim)
                            else
                              Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(14, enabled ? ink : dim),
                              ),
                            fitted(
                              status,
                              12,
                              live
                                  ? _liveText
                                  : a?.unknown == true
                                  ? warn
                                  : dim,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (a != null && a.holdable)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: SizedBox(
                width: 48,
                height: 50,
                child: _HoldTarget(
                  action: a,
                  armed: armed,
                  enabled: enabled,
                  hold: hold,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Picker extends StatefulWidget {
  const _Picker({
    required this.model,
    required this.token,
    required this.actions,
    required this.initial,
  });
  final ScreenModel model;
  final String token;
  final Map<String, DeckAction> actions;
  final List<String> initial;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late final selected = widget.initial.toList();
  late final names = {...widget.initial, ...widget.actions.keys};
  String query = '';
  @override
  void initState() {
    super.initState();
    widget.model.addListener(_check);
  }

  void _check() {
    if (_stateToken(widget.model) != widget.token &&
        ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    widget.model.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = names.where((name) {
      final a = widget.actions[name];
      return query.isEmpty ||
          name.toLowerCase().contains(query) ||
          (a != null &&
              (a.label.toLowerCase().contains(query) ||
                  _categoryLabel(a.category).toLowerCase().contains(query)));
    }).toList();
    return Dialog(
      backgroundColor: const Color(0xff0c1b26),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 610),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.35,
          child: LayoutBuilder(
            builder: (context, box) {
              final compact = box.maxHeight < 340;
              final scope = widget.model.commonDeck ? '通用' : '本船';
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  children: [
                    if (!compact) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: fitted('编辑$scope方案', 18),
                            ),
                          ),
                          Text(
                            '${selected.length} / $_maxKeys',
                            style: type(15, ice),
                          ),
                          TextButton(
                            onPressed: selected.isEmpty
                                ? null
                                : () => setState(selected.clear),
                            child: const Text('清空'),
                          ),
                        ],
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${widget.model.commonDeck ? '本机所有船型共用' : '仅用于当前船型'} · '
                          '${selected.length == _maxKeys ? '已满，先取消一项' : '按选择顺序排列'} · 不发送操作',
                          style: type(13, dim),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      key: const Key('deck-search'),
                      onChanged: (text) =>
                          setState(() => query = text.trim().toLowerCase()),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: '搜索名称、分类或动作 ID',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                    Expanded(
                      child: items.isEmpty
                          ? Center(child: Text('没有匹配的动作', style: type(14, dim)))
                          : ListView.builder(
                              key: ValueKey(query),
                              itemCount: items.length,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemBuilder: (context, i) {
                                final name = items[i],
                                    action = widget.actions[name];
                                final index = selected.indexOf(name);
                                final checked = index >= 0;
                                final enabled =
                                    checked ||
                                    (action != null &&
                                        selected.length < _maxKeys);
                                return ListTile(
                                  key: Key('deck-choice-$name'),
                                  enabled: enabled,
                                  selected: checked,
                                  contentPadding: EdgeInsets.zero,
                                  leading: glyph(
                                    action?.icon ?? 'lock',
                                    21,
                                    checked ? ice : dim,
                                  ),
                                  title: Text(
                                    action?.label ?? name,
                                    style: type(15, enabled ? ink : dim),
                                  ),
                                  subtitle: Text(
                                    action == null
                                        ? '当前不可用 · 可移除'
                                        : '${_categoryLabel(action.category)} · $name',
                                    style: type(12, dim),
                                  ),
                                  trailing: checked
                                      ? Text(
                                          '${index + 1}  ✓',
                                          style: type(15, good),
                                        )
                                      : const Icon(Icons.add, size: 18),
                                  onTap: !enabled
                                      ? null
                                      : () => setState(() {
                                          if (checked) {
                                            selected.remove(name);
                                          } else {
                                            selected.add(name);
                                          }
                                        }),
                                );
                              },
                            ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: [
                        if (compact)
                          Expanded(child: fitted('$scope方案', 13, ice)),
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: selected.isEmpty
                              ? null
                              : () => Navigator.pop(context, selected),
                          child: const Text('保存布局'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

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
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      fitted(armed ? '松开' : '按住', 12, armed ? warn : ice),
                      fitted(armed ? '发送' : '0.8s', 12, armed ? warn : ice),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
