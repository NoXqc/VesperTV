// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../models/channel.dart';
import '../../models/sports.dart';
import '../../models/v_pulse.dart';
import '../../utils/refined_finish.dart' show GlassBlur;
import 'pulse_card.dart' show PulseCard, pulseTeamLabel;
import 'pulse_strip.dart' show PulseStrip;

/// One entry in the V-Pulse menu's "Leagues" picker.
///
/// Built by the caller (never derived from [PulseController.games], since
/// picking a single league hides the other leagues from [PulseController.games]).
@immutable
class PulseFilterChoice {
  const PulseFilterChoice({
    required this.id,
    required this.label,
    this.subtitle,
    this.starred = false,
  });

  final String id;
  final String label;
  final String? subtitle;

  /// Marks the viewer's starred favourite league from Sports Trak.
  final bool starred;
}

/// Opens [PulseMenu] over the live player: a pill just above the cards, the
/// match neither covered nor dimmed (owner, 2026-12-21: "A floating pill type
/// at the bottom of the screen. A menu in the middle of the screen hides the
/// match").
///
/// When [game] is null (e.g. the active league filter currently has no live
/// games), opens directly on the Leagues picker so the viewer can switch back
/// to All leagues.
///
/// No live blur over moving video, and no `SwallowHeldActivate` (the player
/// handles held Down via `HeldKeySwallow`).
Future<void> showPulseMenu(
  BuildContext context, {
  required PulseController controller,
  PulseGame? game,
  void Function(String id)? onHighlights,
  Future<bool>? liveHighlights,
  List<PulseFilterChoice> filterChoices = const [],
  String? selectedFilterId,
  void Function(String filterId)? onFilter,
  VoidCallback? onClose,
}) {
  var closed = false;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: GlassBlur.motion(const Duration(milliseconds: 140)),
    pageBuilder: (dialogContext, _, __) => Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        // Over the cards, also while they are hidden: it never jumps.
        padding: const EdgeInsets.fromLTRB(
            24, 0, 24, 18 + PulseStrip.cardHeight + 12),
        child: PulseMenu(
          controller: controller,
          game: game,
          onHighlights: onHighlights,
          liveHighlights: liveHighlights,
          filterChoices: filterChoices,
          selectedFilterId: selectedFilterId,
          onFilter: onFilter,
          onClose: () {
            if (closed) return;
            closed = true;
            onClose?.call();
            Navigator.of(dialogContext).pop();
          },
        ),
      ),
    ),
  );
}

enum _MenuPage { main, multiview, filter, channel }

/// V-Pulse's Hold Down menu: one row of buttons in a floating pill. Left /
/// Right move along it (round the end too), OK picks, Back steps back.
///
/// Choices (section 1 of `dev-notes/v-pulse-plan.md`, phase 1):
/// - Add to Multiview (this game pre-ticked + tick others → `openInMultiview`)
/// - Game stats (`openStats`)
/// - Change channel (shown when the game has 2+ channels → `chooseChannel`)
/// - Highlights (`onHighlights != null`, and the game ended or has clips
///   already: `liveHighlights`)
/// - Pin as main game (`pin`)
/// - Leagues (shown when `onFilter != null` and `filterChoices` non-empty)
/// - Hide this game (`hide`)
///
/// A choice closes the menu first, then acts: an action that opens a window
/// (stats) had that window closed instead of the menu.
///
/// If the target game disappears from [controller.games] while the menu is open,
/// the menu stays open on that game's last known data and focus stays put.
class PulseMenu extends StatefulWidget {
  const PulseMenu({
    super.key,
    required this.controller,
    this.game,
    required this.onClose,
    this.onHighlights,
    this.liveHighlights,
    this.filterChoices = const [],
    this.selectedFilterId,
    this.onFilter,
  });

  /// Maximum number of simultaneous games Multiview supports.
  static const int maxMultiviewGames = 4;

  /// Goes by itself this long after the last key, like the player's bar
  /// (owner, 2026-12-21: "The menu never disappears"); longer where there is
  /// something to read and tick.
  static const idle = Duration(seconds: 6);
  static const idlePicking = Duration(seconds: 15);

  final PulseController controller;

  /// Target game; null opens directly on the Leagues picker when the current
  /// league filter has no live games.
  final PulseGame? game;
  final VoidCallback onClose;

  /// Optional callback for Highlights; when null (e.g. App Store builds), the
  /// Highlights row is omitted even for ended games.
  final void Function(String id)? onHighlights;

  /// Whether the game, still on, has clips already; asked while the menu
  /// opens, the button comes when they are there.
  final Future<bool>? liveHighlights;

  /// Caller-supplied choices for "Leagues" (All leagues, Favourite league,
  /// individual live leagues).
  final List<PulseFilterChoice> filterChoices;
  final String? selectedFilterId;
  final void Function(String filterId)? onFilter;

  @override
  State<PulseMenu> createState() => _PulseMenuState();
}

class _PulseMenuState extends State<PulseMenu> {
  PulseGame? _game;
  late _MenuPage _page;

  final FocusScopeNode _scopeNode = FocusScopeNode();
  final FocusNode _multiviewRowNode = FocusNode();
  final FocusNode _statsRowNode = FocusNode();
  final FocusNode _channelRowNode = FocusNode();
  final FocusNode _highlightsRowNode = FocusNode();
  final FocusNode _pinRowNode = FocusNode();
  final FocusNode _filterRowNode = FocusNode();
  final FocusNode _hideRowNode = FocusNode();

  final FocusNode _multiviewConfirmNode = FocusNode();
  final Map<String, FocusNode> _multiviewItemNodes = {};
  final Map<String, FocusNode> _filterItemNodes = {};
  final Map<String, FocusNode> _channelItemNodes = {};

  final Set<String> _pickedMultiviewIds = {};

  @override
  void initState() {
    super.initState();
    _game = widget.game;
    _page = _game == null ? _MenuPage.filter : _MenuPage.main;
    if (_game case final g?) {
      _pickedMultiviewIds.add(g.id);
    }
    widget.controller.addListener(_onControllerChanged);
    if (_page == _MenuPage.filter && widget.filterChoices.isNotEmpty) {
      final selected = widget.filterChoices
          .where((c) => c.id == widget.selectedFilterId)
          .firstOrNull;
      _focusSoon(_filterNodeFor((selected ?? widget.filterChoices.first).id));
    } else {
      _focusSoon(_multiviewRowNode);
    }
    _used();
    widget.liveHighlights?.then((some) {
      if (some && mounted) setState(() => _liveClips = true);
    });
  }

  bool _liveClips = false;

  Timer? _idleTimer;

  void _used() {
    _idleTimer?.cancel();
    _idleTimer = Timer(
        _page == _MenuPage.main ? PulseMenu.idle : PulseMenu.idlePicking,
        widget.onClose);
  }

  void _openPage(_MenuPage page) {
    setState(() => _page = page);
    _used();
  }

  @override
  void didUpdateWidget(covariant PulseMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.game?.id != widget.game?.id) {
      _game = widget.game;
      _pickedMultiviewIds.clear();
      if (_game case final g?) {
        _pickedMultiviewIds.add(g.id);
      }
    }
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    _scopeNode.dispose();
    _multiviewRowNode.dispose();
    _statsRowNode.dispose();
    _channelRowNode.dispose();
    _highlightsRowNode.dispose();
    _pinRowNode.dispose();
    _filterRowNode.dispose();
    _hideRowNode.dispose();
    _multiviewConfirmNode.dispose();
    for (final n in _multiviewItemNodes.values) {
      n.dispose();
    }
    for (final n in _filterItemNodes.values) {
      n.dispose();
    }
    for (final n in _channelItemNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final currentGame = _game;
    final fresh = currentGame == null
        ? null
        : widget.controller.games
            .where((g) => g.id == currentGame.id)
            .firstOrNull;
    final wasHighlightsVisible = _showHighlights;
    if (fresh != null) {
      _game = fresh;
    }
    // If the game disappeared from controller.games, keep _game on its last
    // data so the menu stays open and focus remains untouched.
    final nowHighlightsVisible = _showHighlights;

    // Keep Multiview focus anchored if a secondary candidate disappeared while
    // focused.
    var needsMultiviewRefocus = false;
    if (_page == _MenuPage.multiview && _game != null) {
      final candidateIds = _multiviewCandidates().map((g) => g.id).toSet();
      _pickedMultiviewIds.removeWhere(
        (id) => id != _game!.id && !candidateIds.contains(id),
      );
      for (final entry in _multiviewItemNodes.entries) {
        if (entry.value.hasFocus && !candidateIds.contains(entry.key)) {
          needsMultiviewRefocus = true;
          break;
        }
      }
    }

    // Keep Change channel focus anchored if the focused channel disappeared.
    var needsChannelRefocus = false;
    if (_page == _MenuPage.channel && _game != null) {
      final channelIds = {for (final c in _channelChoices()) c.id};
      for (final entry in _channelItemNodes.entries) {
        if (entry.value.hasFocus && !channelIds.contains(entry.key)) {
          needsChannelRefocus = true;
          break;
        }
      }
    }

    setState(() {});

    if (wasHighlightsVisible &&
        !nowHighlightsVisible &&
        _page == _MenuPage.main &&
        _highlightsRowNode.hasFocus) {
      _focusSoon(_statsRowNode);
    } else if (!_showChannel &&
        _page == _MenuPage.main &&
        _channelRowNode.hasFocus) {
      _focusSoon(_statsRowNode);
    } else if (needsMultiviewRefocus) {
      _focusSoon(_multiviewConfirmNode);
    } else if (needsChannelRefocus && _game != null) {
      final choices = _channelChoices();
      if (choices.isEmpty) {
        _openPage(_MenuPage.main);
        _focusSoon(_statsRowNode);
      } else {
        final currentId = widget.controller.channelOf(_game!.id)?.id;
        final target = choices.where((c) => c.id == currentId).firstOrNull ??
            choices.first;
        _focusSoon(_channelNodeFor(target.id));
      }
    }
  }

  /// Distinct channels for [_game], best first. If the game plays on a channel
  /// picked elsewhere (not in `matches`), it comes first.
  List<Channel> _channelChoices() {
    final g = _game;
    if (g == null) return const [];
    final list = <Channel>[];
    final seen = <String>{};
    for (final m in g.live.matches) {
      if (seen.add(m.channel.id)) list.add(m.channel);
    }
    final current = widget.controller.channelOf(g.id);
    if (current != null && seen.add(current.id)) {
      list.insert(0, current);
    }
    return list;
  }

  bool get _showChannel => _channelChoices().length >= 2;

  bool get _showHighlights =>
      _game != null &&
      widget.onHighlights != null &&
      (_liveClips || _game!.badge == PulseBadge.ended);

  bool get _showFilter =>
      widget.onFilter != null && widget.filterChoices.isNotEmpty;

  List<PulseGame> _multiviewCandidates() {
    final g = _game;
    if (g == null) return const [];
    final list = <PulseGame>[g];
    final seen = <String>{g.id};
    for (final item in widget.controller.games) {
      if (seen.add(item.id)) list.add(item);
    }
    return list;
  }

  FocusNode _multiviewNodeFor(String id) =>
      _multiviewItemNodes.putIfAbsent(id, FocusNode.new);

  FocusNode _filterNodeFor(String id) =>
      _filterItemNodes.putIfAbsent(id, FocusNode.new);

  FocusNode _channelNodeFor(String id) =>
      _channelItemNodes.putIfAbsent(id, FocusNode.new);

  void _focusSoon(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (node.canRequestFocus && node.context != null) {
        node.requestFocus();
      } else {
        _ensureFocusSomewhere();
      }
    });
  }

  void _ensureFocusSomewhere() {
    if (!mounted) return;
    if (_scopeNode.hasFocus) return;
    switch (_page) {
      case _MenuPage.main:
        if (_multiviewRowNode.context != null) {
          _multiviewRowNode.requestFocus();
        }
      case _MenuPage.multiview:
        if (_multiviewConfirmNode.context != null) {
          _multiviewConfirmNode.requestFocus();
        }
      case _MenuPage.filter:
        if (widget.filterChoices.isNotEmpty) {
          final targetId =
              widget.selectedFilterId ?? widget.filterChoices.first.id;
          final node = _filterItemNodes[targetId] ??
              _filterItemNodes[widget.filterChoices.first.id];
          if (node != null && node.context != null) {
            node.requestFocus();
          }
        }
      case _MenuPage.channel:
        final g = _game;
        final choices = _channelChoices();
        if (g != null && choices.isNotEmpty) {
          final currentId = widget.controller.channelOf(g.id)?.id;
          final target = choices.where((c) => c.id == currentId).firstOrNull ??
              choices.first;
          final node = _channelItemNodes[target.id];
          if (node != null && node.context != null) {
            node.requestFocus();
          }
        }
    }
  }

  void _handleBack() {
    if (_page == _MenuPage.multiview && _game != null) {
      _openPage(_MenuPage.main);
      _focusSoon(_multiviewRowNode);
      return;
    }
    if (_page == _MenuPage.filter && _game != null) {
      _openPage(_MenuPage.main);
      _focusSoon(_filterRowNode);
      return;
    }
    if (_page == _MenuPage.channel && _game != null) {
      _openPage(_MenuPage.main);
      _focusSoon(_showChannel ? _channelRowNode : _statsRowNode);
      return;
    }
    widget.onClose();
  }

  void _openMultiviewPicker() {
    final g = _game;
    if (g == null) return;
    _pickedMultiviewIds.add(g.id);
    _openPage(_MenuPage.multiview);
    final candidates = _multiviewCandidates();
    // Focus the second game if available so the user can immediately tick it,
    // otherwise focus the confirm row.
    final initialNode = candidates.length > 1
        ? _multiviewNodeFor(candidates[1].id)
        : _multiviewConfirmNode;
    _focusSoon(initialNode);
  }

  void _openFilterPicker() {
    if (!_showFilter) return;
    _openPage(_MenuPage.filter);
    final selected = widget.filterChoices
        .where((c) => c.id == widget.selectedFilterId)
        .firstOrNull;
    final target = selected ?? widget.filterChoices.first;
    _focusSoon(_filterNodeFor(target.id));
  }

  void _openChannelPicker() {
    final g = _game;
    final choices = _channelChoices();
    if (g == null || choices.length < 2) return;
    _openPage(_MenuPage.channel);
    final currentId = widget.controller.channelOf(g.id)?.id;
    final target =
        choices.where((c) => c.id == currentId).firstOrNull ?? choices.first;
    _focusSoon(_channelNodeFor(target.id));
  }

  void _toggleMultiviewGame(String id) {
    setState(() {
      if (_pickedMultiviewIds.contains(id)) {
        if (_pickedMultiviewIds.length > 1) {
          _pickedMultiviewIds.remove(id);
        }
      } else if (_pickedMultiviewIds.length < PulseMenu.maxMultiviewGames) {
        _pickedMultiviewIds.add(id);
      }
    });
  }

  void _confirmMultiview() {
    final candidates = _multiviewCandidates();
    final ordered = [
      for (final g in candidates)
        if (_pickedMultiviewIds.contains(g.id)) g.id,
    ];
    if (ordered.isEmpty) return;
    widget.onClose();
    widget.controller.openInMultiview(ordered);
  }

  String? _selectedFilterLabel() {
    final id = widget.selectedFilterId;
    if (id == null) return null;
    for (final c in widget.filterChoices) {
      if (c.id == id) {
        return c.starred && (c.subtitle?.isNotEmpty ?? false)
            ? c.subtitle
            : c.label;
      }
    }
    return null;
  }

  /// The buttons of the page shown, in order: Left / Right go along them.
  List<FocusNode> get _nodes => switch (_page) {
        _MenuPage.main => [
            _multiviewRowNode,
            _statsRowNode,
            if (_showChannel) _channelRowNode,
            if (_showHighlights) _highlightsRowNode,
            _pinRowNode,
            if (_showFilter) _filterRowNode,
            _hideRowNode,
          ],
        _MenuPage.multiview => [
            for (final g in _multiviewCandidates()) _multiviewNodeFor(g.id),
            _multiviewConfirmNode,
          ],
        _MenuPage.filter => [
            for (final c in widget.filterChoices) _filterNodeFor(c.id),
          ],
        _MenuPage.channel => [
            for (final c in _channelChoices()) _channelNodeFor(c.id),
          ],
      };

  void _move(int by) {
    final nodes = _nodes;
    if (nodes.isEmpty) return;
    final at = nodes.indexWhere((n) => n.hasFocus);
    if (at < 0) {
      _ensureFocusSomewhere();
      return;
    }
    nodes[(at + by) % nodes.length].requestFocus();
  }

  String _gameLabel(SportsGame g) =>
      '${pulseTeamLabel(g.first)} ${g.joiner} ${pulseTeamLabel(g.second)}';

  String? _score(SportsGame g) {
    if (widget.controller.hideScores || g.state == GameState.pre) return null;
    final first = g.first.score ?? '', second = g.second.score ?? '';
    return first.isEmpty || second.isEmpty ? null : '$first – $second';
  }

  /// The small line over the pill: the game, or what to pick.
  String _title() => switch (_page) {
        _MenuPage.main =>
          _game == null ? tr('Leagues') : _gameLabel(_game!.game),
        _MenuPage.multiview => '${tr('Add to Multiview')} · '
              '${tr('Pick up to {max} games', {
                'max': PulseMenu.maxMultiviewGames
              })}',
        _MenuPage.filter => tr('Leagues'),
        _MenuPage.channel => tr('Change channel'),
      };

  List<Widget> _mainButtons() {
    final g = _game;
    if (g == null) return const [];
    return [
      _PulseMenuButton(
        key: const ValueKey('pulse-menu-multiview'),
        focusNode: _multiviewRowNode,
        icon: Icons.grid_view_rounded,
        label: tr('Add to Multiview'),
        onTap: _openMultiviewPicker,
      ),
      _PulseMenuButton(
        key: const ValueKey('pulse-menu-stats'),
        focusNode: _statsRowNode,
        icon: Icons.bar_chart_rounded,
        label: tr('Game stats'),
        onTap: () {
          widget.onClose();
          widget.controller.openStats(g.id);
        },
      ),
      if (_showChannel)
        _PulseMenuButton(
          key: const ValueKey('pulse-menu-channel'),
          focusNode: _channelRowNode,
          icon: Icons.tv_rounded,
          label: tr('Change channel'),
          onTap: _openChannelPicker,
        ),
      if (_showHighlights)
        _PulseMenuButton(
          key: const ValueKey('pulse-menu-highlights'),
          focusNode: _highlightsRowNode,
          icon: Icons.play_circle_outline_rounded,
          label: tr('Highlights'),
          onTap: () {
            widget.onClose();
            widget.onHighlights!(g.id);
          },
        ),
      _PulseMenuButton(
        key: const ValueKey('pulse-menu-pin'),
        focusNode: _pinRowNode,
        icon: g.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        label: g.pinned ? tr('Pinned as main game') : tr('Pin as main game'),
        on: g.pinned,
        onTap: () {
          widget.onClose();
          widget.controller.pin(g.id);
        },
      ),
      if (_showFilter)
        _PulseMenuButton(
          key: const ValueKey('pulse-menu-filter'),
          focusNode: _filterRowNode,
          icon: Icons.filter_list_rounded,
          label: tr('Leagues'),
          // "All leagues", the first choice, says nothing new and
          // seven buttons are wide.
          detail: widget.selectedFilterId == widget.filterChoices.first.id
              ? null
              : _selectedFilterLabel(),
          onTap: _openFilterPicker,
        ),
      _PulseMenuButton(
        key: const ValueKey('pulse-menu-hide'),
        focusNode: _hideRowNode,
        icon: Icons.visibility_off_outlined,
        label: tr('Hide this game'),
        onTap: () {
          widget.onClose();
          widget.controller.hide(g.id);
        },
      ),
    ];
  }

  List<Widget> _multiviewButtons() => [
        for (final item in _multiviewCandidates())
          _PulseMenuButton(
            key: ValueKey('pulse-menu-mv-${item.id}'),
            focusNode: _multiviewNodeFor(item.id),
            icon: _pickedMultiviewIds.contains(item.id)
                ? Icons.check_box_rounded
                : Icons.check_box_outline_blank_rounded,
            label: _gameLabel(item.game),
            detail: _score(item.game),
            on: _pickedMultiviewIds.contains(item.id),
            onTap: () => _toggleMultiviewGame(item.id),
          ),
      ];

  List<Widget> _filterButtons() => [
        for (final choice in widget.filterChoices)
          _PulseMenuButton(
            key: ValueKey('pulse-menu-filter-${choice.id}'),
            focusNode: _filterNodeFor(choice.id),
            icon: choice.starred
                ? (choice.id == widget.selectedFilterId
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded)
                : (choice.id == widget.selectedFilterId
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded),
            label: choice.label,
            detail: choice.subtitle,
            on: choice.id == widget.selectedFilterId,
            onTap: () {
              widget.onClose();
              widget.onFilter!(choice.id);
            },
          ),
      ];

  List<Widget> _channelButtons() {
    final g = _game;
    if (g == null) return const [];
    final currentId = widget.controller.channelOf(g.id)?.id;
    return [
      for (final channel in _channelChoices())
        _PulseMenuButton(
          key: ValueKey('pulse-menu-channel-${channel.id}'),
          focusNode: _channelNodeFor(channel.id),
          icon: channel.id == currentId
              ? Icons.radio_button_checked_rounded
              : Icons.radio_button_unchecked_rounded,
          label: channel.name,
          on: channel.id == currentId,
          onTap: () {
            widget.onClose();
            if (channel.id != currentId) {
              widget.controller.chooseChannel(g.id, channel);
            }
          },
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final score =
        _page == _MenuPage.main && _game != null ? _score(_game!.game) : null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _handleBack,
          // The remote's Back comes as Android's own Back ([PopScope]):
          // taken here too, one press did two things.
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
          // One row: nowhere to go.
          const SingleActivator(LogicalKeyboardKey.arrowUp): () {},
          const SingleActivator(LogicalKeyboardKey.arrowDown): () {},
        },
        child: FocusScope(
          node: _scopeNode,
          autofocus: true,
          onKeyEvent: (_, __) {
            _used();
            return KeyEventResult.ignored;
          },
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(_title(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _titleStyle),
                    ),
                    if (score != null)
                      Text('  $score',
                          style:
                              _titleStyle.copyWith(color: PulseCard.goldEdge)),
                  ],
                ),
                const SizedBox(height: 6),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xC70B0E14),
                    borderRadius: BorderRadius.circular(_radius),
                    border: Border.all(color: const Color(0x4DFFFFFF)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(_radius),
                    child: Padding(
                      padding: const EdgeInsets.all(5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: SingleChildScrollView(
                              key: ValueKey(_page),
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: switch (_page) {
                                  _MenuPage.main => _mainButtons(),
                                  _MenuPage.multiview => _multiviewButtons(),
                                  _MenuPage.filter => _filterButtons(),
                                  _MenuPage.channel => _channelButtons(),
                                },
                              ),
                            ),
                          ),
                          // Always in view, however many games there are:
                          // Left from the first one reaches it too.
                          if (_page == _MenuPage.multiview) ...[
                            const SizedBox(
                                height: 22,
                                child: VerticalDivider(
                                    width: 9, color: Color(0x33FFFFFF))),
                            _PulseMenuButton(
                              key: const ValueKey('pulse-menu-mv-confirm'),
                              focusNode: _multiviewConfirmNode,
                              icon: Icons.check_circle_outline_rounded,
                              label: tr('Open in Multiview'),
                              detail: '${_pickedMultiviewIds.length} / '
                                  '${PulseMenu.maxMultiviewGames}',
                              onTap: _confirmMultiview,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _radius = 24.0;
  static TextStyle get _titleStyle => TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      color: Colors.white,
      shadows: GlassBlur.shadows(const [
        Shadow(color: Color(0xE6000000), blurRadius: 5),
        Shadow(color: Color(0xCC000000), blurRadius: 2),
      ]));
}

/// One button of the pill: gold with the remote on it, a gold icon when it
/// is on (ticked, pinned, chosen).
class _PulseMenuButton extends StatefulWidget {
  const _PulseMenuButton({
    super.key,
    required this.focusNode,
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.on = false,
  });

  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final String? detail;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_PulseMenuButton> createState() => _PulseMenuButtonState();
}

class _PulseMenuButtonState extends State<_PulseMenuButton> {
  late bool _focused = widget.focusNode.hasFocus;

  void _onFocus(bool focused) {
    setState(() => _focused = focused);
    // jumpTo-like: no scroll animation on a weak box.
    if (focused) Scrollable.ensureVisible(context, alignment: 0.5);
  }

  @override
  Widget build(BuildContext context) {
    final text = _focused ? const Color(0xFF14110A) : Colors.white;
    final detail = widget.detail;
    return InkWell(
      focusNode: widget.focusNode,
      onFocusChange: _onFocus,
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(19),
      focusColor: Colors.transparent,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: _focused ? PulseCard.goldEdge : null,
          borderRadius: BorderRadius.circular(19),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(widget.icon,
                size: 17,
                color: widget.on && !_focused ? PulseCard.goldEdge : text),
            const SizedBox(width: 6),
            Text(widget.label,
                maxLines: 1,
                style: TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w600, color: text)),
            if (detail != null && detail.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(detail,
                  maxLines: 1,
                  style: TextStyle(
                      fontSize: 11.5,
                      color: _focused
                          ? const Color(0xB314110A)
                          : const Color(0xB3FFFFFF))),
            ],
          ],
        ),
      ),
    );
  }
}
