import '../widgets/glass_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/sports.dart';
import '../services/app_preferences.dart';
import '../services/sports_league_search.dart';
import '../services/storage_service.dart';
import '../utils/constants.dart';
import '../utils/touch_device.dart';
import '../utils/tv_theme.dart';
import '../utils/typing_pause.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/settings_scaffold.dart';
import '../widgets/sports_widgets.dart';
import '../widgets/game_score_alert_menu_tile.dart';
import '../widgets/tv_menu_tile.dart';
import '../widgets/tv_text_field_gate.dart';
import '../l10n/l10n.dart';

const _bankSports = [
  ('football', 'Football 🏈'),
  ('soccer', 'Football ⚽'),
  ('hockey', 'Hockey 🏒'),
  ('basketball', 'Basketball 🏀'),
  ('baseball', 'Baseball ⚾'),
  ('golf', 'Golf ⛳'),
  ('fighting', 'Fighting 🥊'),
  ('racing', 'Motorsport 🏎️'),
  ('tennis', 'Tennis 🎾'),
  ('rugby', 'Rugby 🏉'),
  ('cricket', 'Cricket 🏏'),
  ('darts', 'Darts 🎯'),
  ('volleyball', 'Volleyball 🏐'),
  ('australian-football', 'Australian football 🏉'),
];

String _bankSport(SportsLeague league) => switch (league.sport) {
      'mma' || 'boxing' || 'wrestling' => 'fighting',
      'rugby-league' => 'rugby',
      final sport => sport,
    };

/// Which leagues the Sports tab shows, and which extra leagues it knows.
///
/// "Your leagues" = the 13 base leagues ([kSportsLeagues], can be hidden but
/// never removed) plus leagues added from the bank. OK toggles shown/hidden;
/// holding OK opens the league's menu: make it the favourite (Sports Trak
/// opens on it, its games lead the player's Live now) and, for an added
/// league, send it back to the bank. "League bank" =
/// [kSportsLeagueBank] minus what's added, in collapsible sports; OK adds (and
/// shows) a league. Saves on every change; pops `true` if anything changed.
///
/// The search box on top (Up from a column's first row) filters both
/// columns by name; the bank then lists its matches without sport headings,
/// best first. Down goes to the results, Back clears the search first.
///
/// Two columns side by side on a wide screen (Left/Right switch column,
/// explicit like the rest of Sports — CLAUDE.md §10), one list on a phone.
class SportsLeagueManagerScreen extends StatefulWidget {
  const SportsLeagueManagerScreen({super.key});

  @override
  State<SportsLeagueManagerScreen> createState() =>
      _SportsLeagueManagerScreenState();
}

class _SportsLeagueManagerScreenState extends State<SportsLeagueManagerScreen> {
  late final StorageService _storage = context.read<StorageService>();

  /// Shown league ids, in the Sports tab's chip order.
  late List<String> _shown;

  /// Added bank league ids, in the order added.
  late List<String> _added;

  /// The favourite league id, or null.
  late String? _favorite = _storage.getSportsFavoriteLeague();
  bool _changed = false;

  final _yoursScope = FocusScopeNode(debugLabel: 'leagues-yours');
  final _bankScope = FocusScopeNode(debugLabel: 'leagues-bank');
  final Map<String, FocusNode> _nodes = {};
  final Set<String> _expandedSports = {};

  final _search = TextEditingController();
  final _searchNode = FocusNode(debugLabel: 'leagues-search');

  /// What the lists are filtered by: the field's text once typing rests (a
  /// TV box draws its keyboard in the same frames; elsewhere almost at once).
  late final TypingPause _typed = TypingPause(_search, _refresh,
      wait: context.read<AppPreferences>().isTelevision
          ? null
          : TypingWait(textWait: const Duration(milliseconds: 200)));

  bool get _searching => _typed.text.isNotEmpty;

  /// Only the page's first frame hands its focus out by itself: a first row
  /// built later (a filter, a cleared search) would take the remote from the
  /// field in the middle of a word.
  bool _opening = true;

  FocusNode _node(String id) => _nodes.putIfAbsent(id, FocusNode.new);

  @override
  void initState() {
    super.initState();
    _added = [
      for (final id in _storage.getSportsAddedLeagues())
        if (kSportsLeagueBank.any((l) => l.id == id)) id,
    ];
    _shown = [
      for (final id in _storage.getSportsLeagues() ?? kDefaultSportsLeagueIds)
        if (_isAvailable(id)) id,
    ];
    if (_shown.isEmpty) _shown = [...kDefaultSportsLeagueIds];
    _typed.listen();
    WidgetsBinding.instance.addPostFrameCallback((_) => _opening = false);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _typed.dispose();
    _search.dispose();
    _searchNode.dispose();
    _yoursScope.dispose();
    _bankScope.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  bool _isAvailable(String id) =>
      kSportsLeagues.any((l) => l.id == id) || _added.contains(id);

  List<SportsLeague> get _yours {
    final all = [
      ...kSportsLeagues,
      for (final id in _added) sportsLeagueById(id)!,
    ];
    return _searching ? _found(all) : all;
  }

  List<SportsLeague> _found(List<SportsLeague> leagues) =>
      searchSportsLeagues(_typed.text, leagues, sportNames: (l) {
        final label = _sportLabel(l);
        return [label, tr(label), l.sport];
      });

  static String _sportLabel(SportsLeague l) => _bankSports
      .firstWhere((s) => s.$1 == _bankSport(l), orElse: () => (l.sport, ''))
      .$2;

  List<SportsLeague> get _bank => [
        for (final (sport, _) in _bankSports)
          for (final l in kSportsLeagueBank)
            if (_bankSport(l) == sport && !_added.contains(l.id)) l
      ];

  /// The exact visible row order, including sport headers. Collapsed leagues
  /// never participate in traversal or focus restoration after an addition.
  /// While searching: the matches alone, best first.
  List<String> _bankRows(List<SportsLeague> bank) {
    if (_searching) return [for (final l in _found(bank)) l.id];
    return [
      for (final (sport, _) in _bankSports)
        if (bank.any((l) => _bankSport(l) == sport)) ...[
          'bank-sport:$sport',
          if (_expandedSports.contains(sport))
            for (final l in bank)
              if (_bankSport(l) == sport) l.id,
        ],
    ];
  }

  Future<void> _save() async {
    _changed = true;
    // A hidden or sent-back league stops being the favourite.
    if (_favorite != null && !_shown.contains(_favorite)) _favorite = null;
    await _storage.setSportsAddedLeagues(_added);
    await _storage.setSportsLeagues(_shown);
    await _storage.setSportsFavoriteLeague(_favorite);
  }

  /// Hold OK on one of your leagues: favourite on/off, send back (added).
  Future<void> _openMenu(SportsLeague l) async {
    final favorite = _favorite == l.id;
    final action = await showGlassMenu<String>(
      context: context,
      // Opened by a hold: drop the held OK's repeats.
      builder: (context) => SwallowHeldActivate(
        child: GlassMenuDialog(
          title: Text(l.name),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TvMenuTile(
                  autofocus: true,
                  icon: favorite ? Icons.star_outline : Icons.star,
                  title: favorite
                      ? tr('Remove from favourite')
                      : tr('Make favourite league'),
                  subtitle: favorite
                      ? null
                      : tr(
                          '{tab} opens on it and its games come first in Live now',
                          {'tab': AppConstants.sportsTabName}),
                  onTap: () => Navigator.of(context).pop('favorite'),
                ),
                LeagueGoalAlertMenuTile(
                    league: l, onDone: () => Navigator.of(context).pop()),
                if (!l.isBase)
                  TvMenuTile(
                    icon: Icons.remove_circle_outline,
                    title: tr('Send back to the league bank'),
                    onTap: () => Navigator.of(context).pop('remove'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'favorite') {
      setState(() {
        _favorite = favorite ? null : l.id;
        // The favourite is always shown.
        if (!favorite && !_shown.contains(l.id)) _shown.add(l.id);
      });
      await _save();
    } else if (action == 'remove') {
      _remove(l);
    }
  }

  void _toggleShown(SportsLeague l) {
    if (_shown.contains(l.id)) {
      // The Sports tab needs at least one league.
      if (_shown.length == 1) return;
      setState(() => _shown.remove(l.id));
    } else {
      setState(() => _shown.add(l.id));
    }
    _save();
  }

  void _add(SportsLeague l) {
    final rows = _bankRows(_bank);
    final i = rows.indexOf(l.id);
    setState(() {
      _added.add(l.id);
      if (!_shown.contains(l.id)) _shown.add(l.id);
    });
    _save();
    // Prefer the following visible row even when an exhausted sport's header
    // disappears too. If the bank is exhausted, follow the added league left.
    final rest = _bankRows(_bank);
    final next = rows.skip(i + 1).where(rest.contains).firstOrNull;
    final previous =
        rows.take(i).toList().reversed.where(rest.contains).firstOrNull;
    _focusLater(next ?? previous ?? l.id);
  }

  void _remove(SportsLeague l) {
    if (l.isBase) return;
    final yours = _yours;
    final i = yours.indexWhere((y) => y.id == l.id);
    if (_shown.length == 1 && _shown.first == l.id) return;
    setState(() {
      _added.remove(l.id);
      _shown.remove(l.id);
    });
    _save();
    final rest = _yours;
    // A search whose only league went back: it is a bank result now.
    _focusLater(rest.isEmpty ? l.id : rest[i.clamp(0, rest.length - 1)].id);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(tr('{name} is back in the league bank', {'name': l.name})),
        duration: const Duration(seconds: 2)));
  }

  void _focusLater(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusRow(id);
    });
    // From the search box nothing else may be drawing.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _focusRow(String id) {
    final node = _nodes[id];
    // A row the filter took off keeps its old context.
    if (!(node?.context?.mounted ?? false)) return;
    node!.requestFocus();
    Scrollable.ensureVisible(node.context!,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    Scrollable.ensureVisible(node.context!,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  void _focusColumn(FocusScopeNode scope, List<String> rows) {
    if (scope.hasFocus || rows.isEmpty) return;
    if (scope.focusedChild != null) {
      scope.requestFocus();
    } else {
      _focusRow(rows.first);
    }
  }

  void _moveRow(List<String> rows, int direction) {
    final index = rows.indexWhere((id) => _nodes[id]?.hasFocus ?? false);
    if (index < 0) return;
    if (index == 0 && direction < 0) {
      _lastScope = _bankScope.hasFocus ? _bankScope : _yoursScope;
      _searchNode.requestFocus();
      return;
    }
    _focusRow(rows[(index + direction).clamp(0, rows.length - 1)]);
  }

  /// From the search box into the lists: the bank's best match (what a
  /// search is for), else yours; with no search, the column it was left from.
  void _focusResults() {
    final yours = [for (final l in _yours) l.id];
    final bank = _bankRows(_bank);
    if (!_searching) {
      final scope = _lastScope;
      if (scope.focusedChild != null) {
        scope.requestFocus();
      } else {
        _focusRow((scope == _bankScope ? bank : yours).firstOrNull ?? '');
      }
      return;
    }
    final target = bank.firstOrNull ?? yours.firstOrNull;
    if (target != null) _focusLater(target);
  }

  /// The column the search box was reached from.
  late FocusScopeNode _lastScope = _yoursScope;

  /// A TV's keyboard closed with the remote still on the box.
  void _searchDone() {
    _typed.now();
    if (_searching) _focusResults();
  }

  /// The keyboard's search key (Enter): on to the results. Instead of the
  /// field's own ending, which drops the focus first: the gate then took it
  /// back from the result.
  void _submitSearch() {
    _typed.now();
    if (_searching && (_bankRows(_bank).isNotEmpty || _yours.isNotEmpty)) {
      _focusResults();
    } else if (context.read<AppPreferences>().isTelevision) {
      TvTextFieldGate.stopEditing(_searchNode);
    } else {
      _searchNode.unfocus();
    }
  }

  void _clearSearch() {
    _search.clear();
    _typed.now();
  }

  Widget _scrollingRows(List<String> rows, List<Widget> tiles) =>
      CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _moveRow(rows, -1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _moveRow(rows, 1),
        },
        // Build every expanded row so the remote can reach past the viewport.
        // The bank is small and collapsed leagues have no mounted rows.
        child: SingleChildScrollView(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: tiles),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final yours = _yours;
    final bank = _bank;
    final yoursRows = [for (final l in yours) l.id];
    final bankRows = _bankRows(bank);
    final yoursTiles = [
      for (final (i, l) in yours.indexed)
        _yourTile(l, autofocus: _opening && i == 0),
      if (yours.isEmpty) _note(tr('No matches.')),
    ];
    final bankTiles = <Widget>[
      if (_searching) ...[
        for (final id in bankRows) _bankTile(sportsLeagueById(id)!),
        if (bankRows.isEmpty) _note(tr('No matches.')),
      ] else ...[
        for (final (sport, label) in _bankSports)
          if (bank.any((l) => _bankSport(l) == sport)) ...[
            _sportTile(sport, label),
            if (_expandedSports.contains(sport))
              for (final l in bank)
                if (_bankSport(l) == sport) _bankTile(l),
          ],
        if (bank.isEmpty) _note(tr('Every league is added.')),
      ],
    ];

    final Widget body;
    if (narrow) {
      body = FocusScope(
        node: _yoursScope,
        child: _scrollingRows(
          [...yoursRows, ...bankRows],
          [
            _columnTitle(tr('Your leagues')),
            ...yoursTiles,
            const SizedBox(height: 12),
            _columnTitle(tr('League bank')),
            ...bankTiles,
          ],
        ),
      );
    } else {
      body = CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _focusColumn(_yoursScope, yoursRows),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _focusColumn(_bankScope, bankRows),
        },
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: FocusScope(
                node: _yoursScope,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _columnTitle(tr('Your leagues')),
                    Expanded(child: _scrollingRows(yoursRows, yoursTiles)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: FocusScope(
                node: _bankScope,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _columnTitle(tr('League bank')),
                    Expanded(child: _scrollingRows(bankRows, bankTiles)),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_search.text.isNotEmpty) {
          _clearSearch();
          _searchNode.requestFocus();
          return;
        }
        Navigator.of(context).pop(_changed);
      },
      child: SportsScreenFrame(
        child: withTvThemeIfNeeded(
          context,
          (context) => Stack(
            children: [
              const Positioned.fill(child: SettingsGradientBackground()),
              Scaffold(
                backgroundColor: Colors.transparent,
                body: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 44,
                          child: Row(
                            children: [
                              const SportsBackButton(),
                              Expanded(
                                child: Text(tr('League manager'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall
                                        ?.copyWith(
                                            fontWeight: FontWeight.w800)),
                              ),
                              if (!narrow) ...[
                                const SizedBox(width: 16),
                                SizedBox(width: 340, child: _searchField()),
                              ],
                            ],
                          ),
                        ),
                        Text(
                            isTouchDevice(context)
                                ? tr('Tap: show/hide or add · Hold: favourite league, or send an added league back to the bank')
                                : tr('OK: show/hide or add · Hold OK: favourite league, or send an added league back to the bank'),
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 13)),
                        const SizedBox(height: 10),
                        if (narrow) ...[
                          _searchField(),
                          const SizedBox(height: 8),
                        ],
                        Expanded(child: body),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchField() {
    final tv = context.read<AppPreferences>().isTelevision;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent ||
            !_searchNode.hasFocus ||
            TvTextFieldGate.isEditing(_searchNode)) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowDown) {
          _typed.now();
          _focusResults();
          return KeyEventResult.handled;
        }
        // Nothing beside or above the box; a keyboard's cursor keeps its
        // Left and Right.
        if (key == LogicalKeyboardKey.arrowUp ||
            (tv &&
                (key == LogicalKeyboardKey.arrowLeft ||
                    key == LogicalKeyboardKey.arrowRight))) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TvTextFieldGate(
        focusNode: _searchNode,
        onTypingEnded: _searchDone,
        builder: (context, readOnly) => ListenableBuilder(
          listenable: _search,
          builder: (context, _) => TextField(
            key: const ValueKey('league-search'),
            controller: _search,
            focusNode: _searchNode,
            readOnly: readOnly,
            textInputAction: TextInputAction.search,
            onEditingComplete: _submitSearch,
            style: const TextStyle(fontSize: 16, color: Colors.white),
            decoration: InputDecoration(
              hintText: tr('Search leagues'),
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.08),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide.none),
              focusedBorder: gatedFieldRing(context, readOnly),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : ExcludeFocus(
                      child: IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: tr('Clear'),
                        onPressed: _clearSearch,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.all(16),
        child: Text(text, style: const TextStyle(color: Colors.white54)),
      );

  Widget _columnTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700)),
      );

  Widget _yourTile(SportsLeague l, {required bool autofocus}) {
    final shown = _shown.contains(l.id);
    final scheme = Theme.of(context).colorScheme;
    final favorite = _favorite == l.id;
    final subtitle = [
      if (favorite) tr('Favourite league'),
      if (!l.isBase) tr('Added · hold to send back'),
    ].join(' · ');
    return HoldToActivate(
      key: ValueKey('yours:${l.id}'),
      onTap: () => _toggleShown(l),
      onHold: () => _openMenu(l),
      child: TvMenuTile(
        focusNode: _node(l.id),
        autofocus: autofocus,
        leading: SportsLogo(url: l.logoUrl, size: 36, fallback: l.shortName),
        title: l.name,
        subtitle: subtitle.isEmpty ? null : subtitle,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (favorite)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Icon(Icons.star, color: scheme.primary),
            ),
          Icon(shown ? Icons.check_circle : Icons.radio_button_unchecked,
              color: shown ? scheme.primary : Colors.white38),
        ]),
        onTap: () => _toggleShown(l),
      ),
    );
  }

  Widget _bankTile(SportsLeague l) {
    return TvMenuTile(
      key: ValueKey('bank:${l.id}'),
      focusNode: _node(l.id),
      leading: SportsLogo(url: l.logoUrl, size: 36, fallback: l.shortName),
      title: l.name,
      // No sport heading above a search result.
      subtitle: _searching ? tr(_sportLabel(l)) : null,
      trailing: const Icon(Icons.add_circle_outline, color: Colors.white54),
      onTap: () => _add(l),
    );
  }

  Widget _sportTile(String sport, String label) {
    final expanded = _expandedSports.contains(sport);
    final id = 'bank-sport:$sport';
    return Semantics(
      expanded: expanded,
      child: TvMenuTile(
        key: ValueKey(id),
        focusNode: _node(id),
        icon: expanded ? Icons.folder_open_outlined : Icons.folder_outlined,
        title: tr(label),
        trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
        onTap: () {
          setState(() {
            if (expanded) {
              _expandedSports.remove(sport);
            } else {
              _expandedSports.add(sport);
            }
          });
          _focusLater(id);
        },
      ),
    );
  }
}
