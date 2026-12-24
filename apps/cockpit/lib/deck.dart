// KKPA-588 · 07 操控台 (R5 touchscreen station).
//
// The game's `ListTriggerableActions` result is the only source of actions.
// The bundled catalog adds Chinese labels, category hints and protected ids;
// unknown ids are always confirmed with their raw id, category and hold mode.
// A gesture sends at most one command. Nothing updates locally after an RPC:
// key faces and the telemetry feedback rail read Frame.state only.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show SynchronousFuture;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model.dart';
import 'skyline.dart';
import 'status_strip.dart';
import 'wings.dart' show circuits;

part 'deck/catalog.dart';
part 'deck/controls.dart';
part 'deck/receipt.dart';

const _pageSize = 12;
const _compactReceiptHeight = 56.0;
const _holdThreshold = Duration(milliseconds: 800);
const _holdDistance = 16.0;
const _holdValue = 800;

const _toolbarFill = Color(0xff21383e);
const _line = Color(0xff294350);
const _plate = Color(0xff102332);
const _holdFill = Color(0xff193650);
const _cardTop = Color(0xff152a37);
const _cardBottom = Color(0xff0e1d2b);
const _cardTopLive = Color(0xff153639);
const _cardBottomLive = Color(0xff10262a);
const _cardLocked = Color(0xff101c27);
const _cardLockedDot = Color(0xff687b80);
const _liveText = Color(0xffa3edd5);

String _stateToken(ScreenModel model) {
  final frame = model.frame;
  final s = frame.state;
  return [
    model.deckRevision,
    model.deckState,
    model.pending,
    s['key'],
    s['seated'],
    s['pilot'],
    frame.seated,
  ].join('|');
}

bool _validActionName(String name) =>
    name.isNotEmpty && RegExp(r'^[!-~]+$').hasMatch(name);

class DeckStation extends StatefulWidget {
  const DeckStation({
    super.key,
    required this.model,
    required this.remote,
    required this.motion,
    required this.height,
    this.store,
  });

  final ScreenModel model;
  final bool remote, motion;
  final double height;
  final DeckOrderStore? store;

  @override
  State<DeckStation> createState() => _DeckStationState();
}

class _DeckStationState extends State<DeckStation> with WidgetsBindingObserver {
  late final _DeckOrder _order;
  late final TextEditingController _search;
  final _scroll = ScrollController();
  // Keep the same editable element (and IME composition) when the window
  // itself moves between the inline, stacked and side-by-side layouts.
  final _toolbarKey = GlobalKey();
  final _receiptKey = GlobalKey();
  static const _verticalInset = 7.0;
  bool _receiptClipped = false, _measuring = false;

  void _trackReceipt() {
    if (_measuring) return;
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measuring = false;
      if (!mounted) return;
      final card = _receiptKey.currentContext?.findRenderObject() as RenderBox?;
      if (card == null || !card.hasSize) return;
      // Measure against the full station, not the shorter scroll viewport
      // while the extra receipt occupies space above the navigation.
      final station = context.findRenderObject()! as RenderBox;
      final top = card.localToGlobal(Offset.zero, ancestor: station).dy;
      final clipped = top < 0 || top + card.size.height > station.size.height;
      if (clipped != _receiptClipped) setState(() => _receiptClipped = clipped);
    });
  }

  DeckCatalog _catalog = DeckCatalog.empty;
  String _query = '';
  String? _category;
  int _page = 0;
  bool _editing = false;
  String? _pick;
  int _editRevision = 0;
  late String _shipKey;
  late String _token;
  late int _revision;

  // One dwell at a time, owned by a pointer ID or a physical key. The timer
  // only changes the prompt; a matching release is required to submit.
  Timer? _holdTimer;
  String? _holdName;
  Object? _holdInput;
  Offset? _holdStart;
  bool _holdArmed = false;
  int _holdRevision = 0;
  String _holdToken = '';
  bool _confirmOpen = false;
  bool _saveFailed = false;

  void _loadOrder(String key) {
    unawaited(
      _order.load(key).then((_) {
        if (!mounted) return;
        setState(() {});
      }),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _order = _DeckOrder(widget.store ?? _defaultStore());
    _search = TextEditingController();
    _scroll.addListener(_trackReceipt);
    _shipKey = _shipKeyOf(widget.model);
    _token = _stateToken(widget.model);
    _revision = widget.model.deckRevision;
    _loadOrder(_shipKey);
    final cached = DeckCatalog.cached;
    if (cached != null) {
      _catalog = cached;
    } else {
      unawaited(
        DeckCatalog.load()
            .then((catalog) {
              if (!mounted) return;
              setState(() => _catalog = catalog);
            })
            .catchError((Object _) {
              // The safety fallback still locks protected ids and confirms unknowns.
            }),
      );
    }
  }

  @override
  void didUpdateWidget(covariant DeckStation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final model = widget.model;
    final nextToken = _stateToken(model);
    final nextKey = _shipKeyOf(model);
    final revision = model.deckRevision;
    if (nextToken != _token) {
      _token = nextToken;
      _cancelHold(rebuild: false);
      if (_editing &&
          (revision != _editRevision ||
              model.deckState != 'ready' ||
              model.pending)) {
        _editing = false;
        _pick = null;
      }
      if (model.pending) {
        _editing = false;
        _pick = null;
      }
      if (nextKey != _shipKey) {
        _shipKey = nextKey;
        _editing = false;
        _pick = null;
        _page = 0;
        _loadOrder(nextKey);
      } else if (revision != _revision) {
        _page = 0;
        _pick = null;
      }
      _revision = revision;
    }
  }

  bool _foreground = true;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MainApp keeps the station mounted beneath settings; overlays must disarm it.
    _foreground = TickerMode.valuesOf(context).enabled;
    if (!_foreground || ModalRoute.isCurrentOf(context) == false) {
      _cancelHold(rebuild: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancelHold();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _holdTimer?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  bool get _interactive {
    final m = widget.model;
    final s = m.frame.state;
    return _foreground &&
        m.deckState == 'ready' &&
        !m.pending &&
        m.frame.seated &&
        s['pilot'] == true;
  }

  bool _canSendNow(DeckAction action, int revision, String token) {
    final m = widget.model;
    return mounted &&
        !_editing &&
        revision == m.deckRevision &&
        token == _stateToken(m) &&
        _interactive &&
        !action.isProtected;
  }

  List<DeckAction> _orderedActions(DeckCatalog catalog) {
    final seen = <String>{};
    final roster = <DeckAction>[];
    for (final raw in widget.model.actions) {
      final name = raw['action_name'];
      if (name is! String || !seen.add(name)) continue;
      if (!_validActionName(name)) continue;
      roster.add(DeckAction.parse(raw, catalog, widget.model.frame.state));
    }
    final saved = _order.get(_shipKey);
    if (saved == null || saved.isEmpty) return roster;
    final byName = {for (final a in roster) a.name: a};
    final ordered = <DeckAction>[];
    for (final name in saved) {
      final a = byName.remove(name);
      if (a != null) ordered.add(a);
    }
    for (final a in roster) {
      if (byName.containsKey(a.name)) ordered.add(a);
    }
    return ordered;
  }

  Future<void> _toggleEdit() async {
    _cancelHold();
    if (_editing) {
      setState(() {
        _editing = false;
        _pick = null;
      });
      return;
    }
    final m = widget.model;
    if (m.deckState != 'ready' || m.pending || m.actions.isEmpty) return;
    setState(() {
      _editing = true;
      _pick = null;
      _editRevision = m.deckRevision;
    });
  }

  Future<void> _togglePick(DeckAction action) {
    if (!_editing) return Future.value();
    if (_pick == null) {
      setState(() => _pick = action.name);
      return Future.value();
    }
    if (_pick == action.name) {
      setState(() => _pick = null);
      return Future.value();
    }
    final catalog = _catalog;
    final names = _orderedActions(catalog).map((a) => a.name).toList();
    final a = names.indexOf(_pick!);
    final b = names.indexOf(action.name);
    if (a >= 0 && b >= 0) {
      final swapped = names[a];
      names[a] = names[b];
      names[b] = swapped;
      final key = _shipKey;
      setState(() {
        _pick = null;
        _saveFailed = false;
      });
      return _order.save(key, names).then((ok) {
        if (mounted && key == _shipKey) {
          setState(() => _saveFailed = !ok);
        }
      });
    }
    setState(() => _pick = null);
    return Future.value();
  }

  void _onCardTap(DeckAction action, String renderedToken, bool editing) {
    final m = widget.model;
    if (!mounted || renderedToken != _stateToken(m) || editing != _editing) {
      return;
    }
    if (_editing) {
      unawaited(_togglePick(action));
      return;
    }
    if (!_interactive || action.isProtected) return;
    final revision = m.deckRevision;
    final token = _stateToken(m);
    if (action.unknown) {
      unawaited(_confirmAction(action, 0, revision, token));
    } else {
      unawaited(m.trigger(action.name, 0, revision, label: action.label));
    }
  }

  void _holdDown(DeckAction action, Object input, Offset? position) {
    if (!_interactive ||
        _editing ||
        _confirmOpen ||
        action.isProtected ||
        !action.holdable) {
      return;
    }
    _cancelHold(rebuild: _holdArmed);
    final revision = widget.model.deckRevision;
    final token = _stateToken(widget.model);
    _holdName = action.name;
    _holdInput = input;
    _holdStart = position;
    _holdRevision = revision;
    _holdToken = token;
    _holdArmed = false;
    _holdTimer = Timer(_holdThreshold, () {
      if (!mounted || _holdName != action.name) return;
      if (_holdInput != input) return;
      if (!_canSendNow(action, revision, token)) {
        _cancelHold();
        return;
      }
      setState(() => _holdArmed = true);
    });
  }

  void _holdMove(DeckAction action, PointerMoveEvent event) {
    if (_holdName != action.name || _holdInput != event.pointer) return;
    final start = _holdStart;
    if (start != null && (event.position - start).distance > _holdDistance) {
      _cancelHold();
    }
  }

  void _holdUp(DeckAction action, Object input) {
    if (_holdName != action.name || _holdInput != input) return;
    final armed = _holdArmed;
    final revision = _holdRevision;
    final token = _holdToken;
    _cancelHold();
    if (!armed || !_canSendNow(action, revision, token)) return;
    if (action.unknown) {
      unawaited(_confirmAction(action, _holdValue, revision, token));
    } else {
      unawaited(
        widget.model.trigger(
          action.name,
          _holdValue,
          revision,
          label: action.label,
        ),
      );
    }
  }

  void _holdCancel(DeckAction action, Object? input) {
    if (_holdName != action.name) return;
    if (input == null
        ? _holdInput is PhysicalKeyboardKey
        : _holdInput == input) {
      _cancelHold();
    }
  }

  void _accessibleHold(DeckAction action, String token) {
    // A screen reader activation has no key-up. Require a second, explicit
    // confirmation of this single hold instead of simulating a timed press.
    if (!action.holdable || _editing) return;
    _cancelHold();
    unawaited(
      _confirmAction(action, _holdValue, widget.model.deckRevision, token),
    );
  }

  void _cancelHold({bool rebuild = true}) {
    final had = _holdName != null || _holdArmed;
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdName = null;
    _holdInput = null;
    _holdStart = null;
    _holdArmed = false;
    if (had && rebuild && mounted) setState(() {});
  }

  Future<void> _confirmAction(
    DeckAction action,
    int hold,
    int revision,
    String token,
  ) async {
    if (_confirmOpen || !mounted) return;
    final m = widget.model;
    if (m.pending ||
        m.deckState != 'ready' ||
        m.deckRevision != revision ||
        _stateToken(m) != token ||
        !_interactive ||
        action.isProtected) {
      return;
    }
    _confirmOpen = true;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _ConfirmDialog(
        model: m,
        action: action,
        hold: hold,
        revision: revision,
        token: token,
      ),
    );
    _confirmOpen = false;
    if (!mounted || ok != true) return;
    if (!_canSendNow(action, revision, token)) return;
    await m.trigger(action.name, hold, revision, label: action.label);
  }

  void _onCategoryChanged(String? value) {
    _cancelHold(rebuild: false);
    setState(() {
      _category = value;
      _page = 0;
      _pick = null;
    });
  }

  void _onQueryChanged(String value) {
    _cancelHold(rebuild: false);
    setState(() {
      _query = value;
      _page = 0;
      _pick = null;
    });
  }

  void _changePage(int page) {
    _cancelHold(rebuild: false);
    setState(() => _page = page);
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _category = null;
      _page = 0;
      _pick = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final model = widget.model;
        final media = MediaQuery.sizeOf(context);
        final w = media.width, h = media.height;
        final viewWidth = box.maxWidth;
        final catalog = _catalog;
        final state = model.deckState;
        final showList = state == 'ready' || state == 'readonly';
        final actions = showList
            ? _orderedActions(catalog)
            : const <DeckAction>[];
        final showReadonlyHint = state == 'readonly' && actions.isNotEmpty;
        final counts = <String, int>{};
        for (final a in actions) {
          counts[a.category] = (counts[a.category] ?? 0) + 1;
        }
        final effectiveCategory =
            _category != null && counts.containsKey(_category)
            ? _category
            : null;
        final query = _query.trim().toLowerCase();
        final filtered = actions
            .where(
              (a) =>
                  (effectiveCategory == null ||
                      a.category == effectiveCategory) &&
                  (query.isEmpty ||
                      a.label.toLowerCase().contains(query) ||
                      a.name.toLowerCase().contains(query)),
            )
            .toList();
        final pages = filtered.isEmpty
            ? 1
            : ((filtered.length + _pageSize - 1) ~/ _pageSize);
        final page = _page.clamp(0, pages - 1);
        final visible = filtered
            .skip(page * _pageSize)
            .take(_pageSize)
            .toList();
        final positions = {
          for (var i = 0; i < actions.length; i++) actions[i].name: i,
        };

        final interactive = _interactive;
        final editing = _editing && state == 'ready' && !model.pending;

        final wide = w >= 1020 && h > 520;
        final short = h <= 520;
        final phone = w <= 680 || short;
        final cols = wide
            ? 4
            : phone
            ? (short && w >= 600 ? 4 : 2)
            : (w <= 815 ? 3 : 4);
        final gap = phone || !wide && pages > 1 ? 8.0 : 10.0;
        final minCard = wide ? 141.0 : (phone ? 134.0 : 146.0);

        final stripH = w < 760 && model.slots.length > 4
            ? 100.0
            : (model.frame.alarms.isNotEmpty && w > 680 ? 50.0 : 62.0);
        const vertical = _verticalInset;
        const toolbarH = 44.0;
        final toolbarGap = wide ? 11.0 : 10.0;
        final pagerH = pages > 1 ? 40.0 : 0.0;
        final pagerGap = pages > 1 ? 6.0 : 0.0;
        const stripGap = 10.0;
        final railBelowH = !wide && !phone ? 370.0 : 0.0;
        final topReceiptH = phone ? _compactReceiptHeight + 10.0 : 0.0;
        final belowRailGap = !wide && !phone && actions.isNotEmpty ? 14.0 : 0.0;
        final readonlyH = showReadonlyHint && wide ? 44.0 : 0.0;
        final orderErrorH = _saveFailed ? 22.0 : 0.0;

        final rows = showList && filtered.isNotEmpty
            ? ((filtered.length < _pageSize ? filtered.length : _pageSize) /
                      cols)
                  .ceil()
            : 0;
        final minGridH = rows <= 0
            ? (phone ? 260.0 : 300.0)
            : rows * minCard + (rows - 1) * gap;
        final fixed =
            vertical * 2 +
            topReceiptH +
            toolbarH +
            toolbarGap +
            orderErrorH +
            readonlyH +
            pagerH +
            pagerGap +
            belowRailGap +
            railBelowH +
            stripGap +
            stripH;

        double? totalHeight;
        double? cardH;
        double gridAreaH = 0;
        if (wide) {
          totalHeight = widget.height > fixed + minGridH
              ? widget.height
              : fixed + minGridH;
          gridAreaH = totalHeight - fixed;
          if (rows > 0) {
            cardH = ((gridAreaH - (rows - 1) * gap) / rows).clamp(
              minCard,
              220.0,
            );
          }
        } else if (showList && filtered.isNotEmpty) {
          // Budget three tablet rows before the first tap, not when the
          // sticky receipt appears. Keep room for the 48 px hold target.
          final room =
              widget.height -
              vertical -
              toolbarH -
              toolbarGap -
              pagerH -
              pagerGap -
              orderErrorH -
              _compactReceiptHeight;
          // Hold face (68 or 74), target (48), padding and border (8).
          final minTabletCard = h <= 850 ? 124.0 : 130.0;
          cardH = phone ? 142.0 : (room / 3 - gap).clamp(minTabletCard, 148.0);
          gridAreaH = rows * cardH + (rows - 1) * gap;
        } else {
          gridAreaH = phone ? 260.0 : 300.0;
        }

        final orderError = _saveFailed
            ? Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    glyph('warn', 15, warn),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '布局未保存 · 仅本次排列生效',
                        key: const Key('deck-order-error'),
                        style: type(13, warn),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              )
            : const SizedBox.shrink();
        final toolbar = MediaQuery.withClampedTextScaling(
          maxScaleFactor: phone ? 1.3 : 2,
          child: _DeckToolbar(
            key: _toolbarKey,
            actionsCount: showList && filtered.isNotEmpty
                ? filtered.length
                : (showList && actions.isNotEmpty ? filtered.length : null),
            label: effectiveCategory == null
                ? '全部分类'
                : _categoryLabel(effectiveCategory),
            counts: counts,
            selected: effectiveCategory,
            query: _query,
            controller: _search,
            phone: phone,
            showCount: !phone,
            editing: editing,
            canEdit:
                state == 'ready' &&
                !model.pending &&
                actions.isNotEmpty &&
                interactive,
            onCategory: _onCategoryChanged,
            onQuery: _onQueryChanged,
            onClearQuery: () {
              _search.clear();
              _onQueryChanged('');
            },
            onEdit: () => unawaited(_toggleEdit()),
          ),
        );

        final pager = pages > 1
            ? _Pager(
                page: page,
                pages: pages,
                onPrev: page > 0 ? () => _changePage(page - 1) : null,
                onNext: page + 1 < pages ? () => _changePage(page + 1) : null,
              )
            : const SizedBox.shrink();

        // Replacing the keyed gesture recognizers cancels a down on an old seat.
        // Keyboard and accessibility activations have no pointer down of their own.
        final renderedToken = _stateToken(model);
        final grid = showList && filtered.isNotEmpty
            ? _DeckGrid(
                items: visible,
                cols: cols,
                cardHeight: cardH ?? minCard,
                gap: gap,
                positions: positions,
                model: model,
                viewportHeight: h,
                editing: editing,
                pick: _pick,
                armedName: _holdArmed ? _holdName : null,
                interactive: interactive,
                onTap: (action) => _onCardTap(action, renderedToken, editing),
                hold: (
                  start: _holdDown,
                  move: _holdMove,
                  release: _holdUp,
                  cancel: _holdCancel,
                  confirm: (action) => _accessibleHold(action, renderedToken),
                ),
              )
            : null;

        final blank = !showList
            ? _blankFor(state)
            : (actions.isEmpty
                  ? _blankFor(state == 'readonly' ? 'readonly' : 'empty')
                  : (filtered.isEmpty
                        ? _Blank(
                            icon: 'deck',
                            title: '没有匹配的动作',
                            detail: '清除筛选以查看完整清单。',
                            action: TextButton(
                              key: const Key('deck-clear-filter'),
                              onPressed: _clearFilters,
                              style: TextButton.styleFrom(
                                backgroundColor: _toolbarFill,
                                foregroundColor: ink,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                ),
                                minimumSize: const Size(44, 44),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                              child: Text('清除筛选', style: type(14, ink)),
                            ),
                          )
                        : null));

        final feedbackRows = _feedbackRows(actions);
        _trackReceipt();
        final sticky =
            _receiptClipped && model.actionDescription != null && !editing;
        final receipt = _ReceiptCard(
          key: _receiptKey,
          announce: !sticky,
          model: model,
          editing: editing,
          motion: widget.motion,
          compact: phone,
        );

        Widget leftColumn({required double gridHeight}) {
          final children = <Widget>[
            toolbar,
            if (_saveFailed) orderError,
            SizedBox(height: toolbarGap),
            if (pages > 1) ...[
              SizedBox(height: pagerH, child: pager),
              SizedBox(height: pagerGap),
            ],
            if (showReadonlyHint) ...[
              _ReadonlyHint(compact: phone),
              SizedBox(height: 8),
            ],
            SizedBox(
              height: gridHeight,
              child: grid == null
                  ? Center(child: blank ?? const SizedBox.shrink())
                  : KeyedSubtree(
                      key: ValueKey((renderedToken, editing)),
                      child: Align(alignment: Alignment.topCenter, child: grid),
                    ),
            ),
          ];
          return Column(mainAxisSize: MainAxisSize.min, children: children);
        }

        final rail = _Rail(
          model: model,
          remote: widget.remote,
          receipt: receipt,
          rows: feedbackRows,
          lastAction: model.lastAction,
        );

        Widget body;
        if (wide) {
          final railW = (viewWidth * 0.2384).clamp(244.0, 378.0);
          final railGap = (viewWidth * 0.0249).clamp(16.0, 34.0);
          final contentHeight = totalHeight! - vertical * 2 - stripGap - stripH;
          body = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: contentHeight),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: leftColumn(gridHeight: gridAreaH)),
                    SizedBox(width: railGap),
                    SizedBox(width: railW, child: rail),
                  ],
                ),
              ),
              const SizedBox(height: stripGap),
              StatusStrip(model),
            ],
          );
        } else if (phone) {
          body = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              receipt,
              const SizedBox(height: 10),
              toolbar,
              if (_saveFailed) orderError,
              SizedBox(height: toolbarGap),
              if (pages > 1) ...[
                SizedBox(height: pagerH, child: pager),
                SizedBox(height: pagerGap),
              ],
              if (showReadonlyHint) ...[
                _ReadonlyHint(compact: true),
                const SizedBox(height: 8),
              ],
              SizedBox(
                height: gridAreaH,
                child: grid == null
                    ? Center(child: blank ?? const SizedBox.shrink())
                    : Align(alignment: Alignment.topCenter, child: grid),
              ),
              const SizedBox(height: stripGap),
              StatusStrip(model),
            ],
          );
        } else {
          body = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              toolbar,
              if (_saveFailed) orderError,
              SizedBox(height: toolbarGap),
              if (pages > 1) ...[
                SizedBox(height: pagerH, child: pager),
                SizedBox(height: pagerGap),
              ],
              if (showReadonlyHint) ...[
                const _ReadonlyHint(compact: false),
                const SizedBox(height: 8),
              ],
              SizedBox(
                height: gridAreaH,
                child: grid == null
                    ? Center(child: blank ?? const SizedBox.shrink())
                    : Align(alignment: Alignment.topCenter, child: grid),
              ),
              if (actions.isNotEmpty) ...[const SizedBox(height: 14), rail],
              const SizedBox(height: stripGap),
              StatusStrip(model),
            ],
          );
        }

        return Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                controller: _scroll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: vertical),
                  child: body,
                ),
              ),
            ),
            if (sticky)
              _ReceiptCard(
                model: model,
                editing: false,
                motion: widget.motion,
                compact: true,
                sticky: true,
              ),
          ],
        );
      },
    );
  }

  Widget _blankFor(String state) => _Blank(
    icon: switch (state) {
      'locked' => 'lock',
      'failed' => 'warn',
      _ => 'deck',
    },
    title: switch (state) {
      'locked' => '已锁定 · ${_seatLabel(widget.model)}',
      'loading' => '正在核对动作…',
      'failed' => '清单读取失败',
      'empty' => '游戏未列出动作',
      'readonly' => '只读浏览',
      _ => '正在核对动作…',
    },
    detail: switch (state) {
      'locked' => '回到驾驶席，等新帧和动作清单核对完成。',
      'failed' => '请检查连接和 Game Telemetry Actions，等待新清单。',
      'loading' => '等待当前座位的可用动作清单。',
      'empty' => '请检查所在座位及游戏允许的操作。',
      'readonly' =>
        widget.remote ? '请在电脑主动连接游戏，再用新版客户端确认配对。' : '自动恢复仅可查看。请前往「我的设备」主动连接游戏。',
      _ => '等待游戏返回动作清单。',
    },
  );

  List<DeckAction> _feedbackRows(List<DeckAction> actions) {
    final byName = {for (final a in actions) a.name: a};
    final order = {
      ?widget.model.lastAction,
      ..._feedbackPriority,
      ...byName.keys,
    };
    return order
        .map((name) => byName[name])
        .whereType<DeckAction>()
        .where((a) => a.feedbackText != null && !a.isProtected)
        .take(3)
        .toList();
  }
}

String _seatLabel(ScreenModel model) {
  final s = model.frame.state;
  if (s['seated'] != true) {
    return switch (s['movement']) {
      1 => '步行',
      2 => '舱外活动',
      _ => '离座',
    };
  }
  if (s['pilot'] != true) return '非驾驶席';
  return '驾驶席';
}
