// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../models/sports.dart';
import '../../models/v_pulse.dart';
import '../../utils/refined_finish.dart' show GlassBlur;
import '../glass_menu.dart';
import '../team_match_card.dart' show TeamCardColors;
import '../tv_menu_tile.dart';
import 'pulse_card.dart'
    show PulseCard, pulseBadgeColor, pulseBadgeLabel, pulseTeamLabel;

/// One entry in the V-Pulse menu's "Which games" picker.
///
/// Built by the caller (never derived from [PulseController.games], since
/// picking a single league hides the other leagues from [PulseController.games]).
@immutable
class PulseFilterChoice {
  const PulseFilterChoice({
    required this.id,
    required this.label,
    this.subtitle,
  });

  final String id;
  final String label;
  final String? subtitle;
}

/// Opens [PulseMenu] as a lightweight overlay dialog over the live player.
///
/// Uses no live blur over moving video (`GlassMenuSurface` without a frost
/// capture draws a dark smoky panel) and does not wrap in `SwallowHeldActivate`
/// (the player handles held Down via `HeldKeySwallow`).
Future<void> showPulseMenu(
  BuildContext context, {
  required PulseController controller,
  required PulseGame game,
  void Function(String id)? onHighlights,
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
    barrierColor: Colors.black45,
    transitionDuration: GlassBlur.motion(const Duration(milliseconds: 140)),
    pageBuilder: (dialogContext, _, __) => Align(
      alignment: const Alignment(0, -0.32),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 112),
        child: PulseMenu(
          controller: controller,
          game: game,
          onHighlights: onHighlights,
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

enum _MenuPage { main, multiview, filter }

/// Compact Hold-Down action menu for V-Pulse.
///
/// Choices (section 1 of `dev-notes/v-pulse-plan.md`, phase 1):
/// - Add to Multiview (this game pre-ticked + tick others → `openInMultiview`)
/// - Game stats (`openStats`)
/// - Highlights (shown only when `onHighlights != null` and `badge == ended`)
/// - Pin as main game (`pin`)
/// - Which games (shown when `onFilter != null` and `filterChoices` non-empty)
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
    required this.game,
    required this.onClose,
    this.onHighlights,
    this.filterChoices = const [],
    this.selectedFilterId,
    this.onFilter,
  });

  /// Maximum number of simultaneous games Multiview supports.
  static const int maxMultiviewGames = 4;

  final PulseController controller;
  final PulseGame game;
  final VoidCallback onClose;

  /// Optional callback for Highlights; when null (e.g. App Store builds), the
  /// Highlights row is omitted even for ended games.
  final void Function(String id)? onHighlights;

  /// Caller-supplied choices for "Which games" (all leagues, one league, My
  /// Teams first, etc.).
  final List<PulseFilterChoice> filterChoices;
  final String? selectedFilterId;
  final void Function(String filterId)? onFilter;

  @override
  State<PulseMenu> createState() => _PulseMenuState();
}

class _PulseMenuState extends State<PulseMenu> {
  late PulseGame _game;
  _MenuPage _page = _MenuPage.main;

  final FocusScopeNode _scopeNode = FocusScopeNode();
  final FocusNode _multiviewRowNode = FocusNode();
  final FocusNode _statsRowNode = FocusNode();
  final FocusNode _highlightsRowNode = FocusNode();
  final FocusNode _pinRowNode = FocusNode();
  final FocusNode _filterRowNode = FocusNode();
  final FocusNode _hideRowNode = FocusNode();

  final FocusNode _multiviewConfirmNode = FocusNode();
  final Map<String, FocusNode> _multiviewItemNodes = {};
  final Map<String, FocusNode> _filterItemNodes = {};

  final Set<String> _pickedMultiviewIds = {};

  @override
  void initState() {
    super.initState();
    _game = widget.game;
    _pickedMultiviewIds.add(_game.id);
    widget.controller.addListener(_onControllerChanged);
    _focusSoon(_multiviewRowNode);
  }

  @override
  void didUpdateWidget(covariant PulseMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.game.id != widget.game.id) {
      _game = widget.game;
      _pickedMultiviewIds
        ..clear()
        ..add(_game.id);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _scopeNode.dispose();
    _multiviewRowNode.dispose();
    _statsRowNode.dispose();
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
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final fresh =
        widget.controller.games.where((g) => g.id == _game.id).firstOrNull;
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
    if (_page == _MenuPage.multiview) {
      final candidateIds = _multiviewCandidates().map((g) => g.id).toSet();
      _pickedMultiviewIds.removeWhere(
        (id) => id != _game.id && !candidateIds.contains(id),
      );
      for (final entry in _multiviewItemNodes.entries) {
        if (entry.value.hasFocus && !candidateIds.contains(entry.key)) {
          needsMultiviewRefocus = true;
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
    } else if (needsMultiviewRefocus) {
      _focusSoon(_multiviewConfirmNode);
    }
  }

  bool get _showHighlights =>
      widget.onHighlights != null && _game.badge == PulseBadge.ended;

  bool get _showFilter =>
      widget.onFilter != null && widget.filterChoices.isNotEmpty;

  List<PulseGame> _multiviewCandidates() {
    final list = <PulseGame>[_game];
    final seen = <String>{_game.id};
    for (final g in widget.controller.games) {
      if (seen.add(g.id)) list.add(g);
    }
    return list;
  }

  FocusNode _multiviewNodeFor(String id) =>
      _multiviewItemNodes.putIfAbsent(id, FocusNode.new);

  FocusNode _filterNodeFor(String id) =>
      _filterItemNodes.putIfAbsent(id, FocusNode.new);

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
    }
  }

  void _handleBack() {
    if (_page == _MenuPage.multiview) {
      setState(() => _page = _MenuPage.main);
      _focusSoon(_multiviewRowNode);
      return;
    }
    if (_page == _MenuPage.filter) {
      setState(() => _page = _MenuPage.main);
      _focusSoon(_filterRowNode);
      return;
    }
    widget.onClose();
  }

  void _openMultiviewPicker() {
    _pickedMultiviewIds.add(_game.id);
    setState(() => _page = _MenuPage.multiview);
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
    setState(() => _page = _MenuPage.filter);
    final selected = widget.filterChoices
        .where((c) => c.id == widget.selectedFilterId)
        .firstOrNull;
    final target = selected ?? widget.filterChoices.first;
    _focusSoon(_filterNodeFor(target.id));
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
      if (c.id == id) return c.label;
    }
    return null;
  }

  Widget _buildHeader(BuildContext context) {
    final g = _game.game;
    final hideScores = widget.controller.hideScores;
    final colors = TeamCardColors.of(g) ?? TeamCardColors.plain;
    final badgeLabel =
        pulseBadgeLabel(_game.badge, g.league, hideScores: hideScores);
    final badgeColor =
        _game.badge != null ? pulseBadgeColor(_game.badge!) : null;

    final String titleText;
    final String? subText;
    switch (_page) {
      case _MenuPage.main:
        titleText =
            '${pulseTeamLabel(g.first)} ${g.joiner} ${pulseTeamLabel(g.second)}';
        final parts = <String>[g.league.shortName];
        if (!hideScores &&
            g.state != GameState.pre &&
            (g.first.score?.isNotEmpty ?? false) &&
            (g.second.score?.isNotEmpty ?? false)) {
          parts.add('${g.first.score} – ${g.second.score}');
        }
        if (!hideScores && g.statusText.isNotEmpty) {
          parts.add(trSports(g.statusText));
        }
        subText = parts.join(' · ');
      case _MenuPage.multiview:
        titleText = tr('Add to Multiview');
        subText = tr(
          'Pick up to {max} games',
          {'max': PulseMenu.maxMultiviewGames},
        );
      case _MenuPage.filter:
        titleText = tr('Which games');
        subText = _selectedFilterLabel();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 30,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(2),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  TeamCardColors.tone(colors.away),
                  TeamCardColors.tone(colors.home),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  titleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                if (subText != null && subText.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xB3FFFFFF),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_page == _MenuPage.main &&
              badgeLabel != null &&
              badgeColor != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                badgeLabel,
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMainList() {
    final filterLabel = _selectedFilterLabel();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TvMenuTile(
          key: const ValueKey('pulse-menu-multiview'),
          focusNode: _multiviewRowNode,
          icon: Icons.grid_view_rounded,
          title: tr('Add to Multiview'),
          onTap: _openMultiviewPicker,
        ),
        TvMenuTile(
          key: const ValueKey('pulse-menu-stats'),
          focusNode: _statsRowNode,
          icon: Icons.bar_chart_rounded,
          title: tr('Game stats'),
          trailing: const SizedBox.shrink(),
          onTap: () {
            widget.onClose();
            widget.controller.openStats(_game.id);
          },
        ),
        if (_showHighlights)
          TvMenuTile(
            key: const ValueKey('pulse-menu-highlights'),
            focusNode: _highlightsRowNode,
            icon: Icons.play_circle_outline_rounded,
            title: tr('Highlights'),
            trailing: const SizedBox.shrink(),
            onTap: () {
              widget.onClose();
              widget.onHighlights!(_game.id);
            },
          ),
        TvMenuTile(
          key: const ValueKey('pulse-menu-pin'),
          focusNode: _pinRowNode,
          icon: _game.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          title: tr('Pin as main game'),
          subtitle: _game.pinned ? tr('Pinned as main game') : null,
          trailing: _game.pinned
              ? const Icon(Icons.check_rounded,
                  size: 18, color: PulseCard.goldEdge)
              : const SizedBox.shrink(),
          onTap: () {
            widget.onClose();
            widget.controller.pin(_game.id);
          },
        ),
        if (_showFilter)
          TvMenuTile(
            key: const ValueKey('pulse-menu-filter'),
            focusNode: _filterRowNode,
            icon: Icons.filter_list_rounded,
            title: tr('Which games'),
            subtitle: filterLabel,
            onTap: _openFilterPicker,
          ),
        TvMenuTile(
          key: const ValueKey('pulse-menu-hide'),
          focusNode: _hideRowNode,
          icon: Icons.visibility_off_outlined,
          title: tr('Hide this game'),
          trailing: const SizedBox.shrink(),
          onTap: () {
            widget.onClose();
            widget.controller.hide(_game.id);
          },
        ),
      ],
    );
  }

  Widget _buildMultiviewList() {
    final candidates = _multiviewCandidates();
    final hideScores = widget.controller.hideScores;
    final playingId = widget.controller.playingId;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in candidates)
          Builder(builder: (context) {
            final g = item.game;
            final checked = _pickedMultiviewIds.contains(item.id);
            final parts = <String>[g.league.shortName];
            if (item.id == playingId) {
              parts.add(tr('Now playing'));
            }
            if (!hideScores &&
                g.state != GameState.pre &&
                (g.first.score?.isNotEmpty ?? false) &&
                (g.second.score?.isNotEmpty ?? false)) {
              parts.add('${g.first.score} – ${g.second.score}');
            }
            return TvMenuTile(
              key: ValueKey('pulse-menu-mv-${item.id}'),
              focusNode: _multiviewNodeFor(item.id),
              icon: checked
                  ? Icons.check_box_rounded
                  : Icons.check_box_outline_blank_rounded,
              title:
                  '${pulseTeamLabel(g.first)} ${g.joiner} ${pulseTeamLabel(g.second)}',
              subtitle: parts.join(' · '),
              trailing: const SizedBox.shrink(),
              onTap: () => _toggleMultiviewGame(item.id),
            );
          }),
      ],
    );
  }

  Widget _buildMultiviewFooter() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(height: 1, color: Color(0x22FFFFFF)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: TvMenuTile(
            key: const ValueKey('pulse-menu-mv-confirm'),
            focusNode: _multiviewConfirmNode,
            icon: Icons.check_circle_outline_rounded,
            title: tr('Open in Multiview'),
            subtitle:
                '${_pickedMultiviewIds.length} / ${PulseMenu.maxMultiviewGames}',
            trailing: const SizedBox.shrink(),
            onTap: _confirmMultiview,
          ),
        ),
      ],
    );
  }

  Widget _buildFilterList() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final choice in widget.filterChoices)
          TvMenuTile(
            key: ValueKey('pulse-menu-filter-${choice.id}'),
            focusNode: _filterNodeFor(choice.id),
            icon: choice.id == widget.selectedFilterId
                ? Icons.radio_button_checked_rounded
                : Icons.radio_button_unchecked_rounded,
            title: choice.label,
            subtitle: choice.subtitle,
            trailing: choice.id == widget.selectedFilterId
                ? const Icon(Icons.check_rounded,
                    size: 18, color: PulseCard.goldEdge)
                : const SizedBox.shrink(),
            onTap: () {
              widget.onClose();
              widget.onFilter!(choice.id);
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    final maxListHeight = _page == _MenuPage.multiview
        ? (screenH * 0.50).clamp(180.0, 320.0)
        : (screenH * 0.66).clamp(220.0, 440.0);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _handleBack,
          const SingleActivator(LogicalKeyboardKey.goBack): _handleBack,
          const SingleActivator(LogicalKeyboardKey.browserBack): _handleBack,
        },
        child: FocusScope(
          node: _scopeNode,
          autofocus: true,
          child: Material(
            type: MaterialType.transparency,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400, minWidth: 300),
              child: GlassMenuSurface(
                radius: 16,
                child: CompactMenus(
                  child: Builder(
                    builder: (menuContext) => CompactMenus.listTheme(
                      menuContext,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildHeader(menuContext),
                          const Divider(height: 1, color: Color(0x22FFFFFF)),
                          ConstrainedBox(
                            constraints:
                                BoxConstraints(maxHeight: maxListHeight),
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              child: switch (_page) {
                                _MenuPage.main => _buildMainList(),
                                _MenuPage.multiview => _buildMultiviewList(),
                                _MenuPage.filter => _buildFilterList(),
                              },
                            ),
                          ),
                          if (_page == _MenuPage.multiview)
                            _buildMultiviewFooter(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
