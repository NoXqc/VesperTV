import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../l10n/l10n.dart';
import '../services/archive_service.dart';
import '../services/archive_stream_list.dart';
import '../services/archive_stream_session.dart';
import '../services/archive_playback_sources.dart';
import '../services/archive_stream_size.dart';
import '../services/storage_service.dart';
import 'archive_playback_settings.dart';
import 'archive_source_panel.dart';
import 'glass_filter_chip.dart';
import 'glass_menu.dart';
import 'hold_to_activate.dart';
import 'stream_badge_row.dart';
import 'tv_dialog_option.dart';
import 'tv_menu_tile.dart';

/// Why nothing is listed when every source sent only links this device
/// leaves out ([ArchiveStreamSession.onlyLeftOut]); null otherwise.
String? onlySkippedMessage(ArchiveStreamSession? session) =>
    session?.onlyLeftOut?.message();

class ArchiveStreamPicker extends StatefulWidget {
  const ArchiveStreamPicker(
      {super.key,
      required this.options,
      this.session,
      this.autoSelect,
      this.settled,
      this.quiet = false,
      this.notice,
      this.title,
      this.details});

  /// What is being played ("The Grinch") and its line ("2018 · Comedy"),
  /// over the wide layout's list.
  final String? title, details;

  /// From this width the sources sit in a panel right of the streams, with
  /// how many of each quality were found ([ArchiveSourcePanel]). Narrower
  /// (a phone held upright): the row of chips over the list.
  static const double wideFrom = 840;
  final List<ArchiveStreamOption> options;

  /// A line under the title, set while the list is open (resume couldn't
  /// find the stream picked last time).
  final ValueListenable<String?>? notice;
  final ArchiveStreamSession? session;
  final Future<ArchiveStreamOption?> Function(List<ArchiveStreamOption>)?
      autoSelect;

  /// [autoSelect] can choose before every source has answered: asked each
  /// time one has.
  final bool Function(ArchiveStreamSession)? settled;

  /// Continue Watching: only a small "Starting…" bar while [autoSelect] looks
  /// for the stream; the list comes when it finds none, or from the bar's
  /// button.
  final bool quiet;
  @override
  State<ArchiveStreamPicker> createState() => _ArchiveStreamPickerState();
}

class _ArchiveStreamPickerState extends State<ArchiveStreamPicker> {
  final Map<String, FocusNode> _nodes = {};
  final List<ArchiveStreamOption> _visible = [];
  String? _source;
  bool _interacted = false, _checked = false;

  /// The small bar ([ArchiveStreamPicker.quiet]) instead of the list.
  late bool _quiet = widget.quiet && widget.autoSelect != null;

  /// The bar's button takes no OK at first: a second press on the card that
  /// opened it asked for the title, not for the list.
  bool _listReady = false;
  Timer? _listReadyTimer;

  /// Search again was pressed and its answers aren't all in: the button
  /// stays (and keeps the remote) until they are.
  bool _searching = false;
  final _searchNode = FocusNode(debugLabel: 'archive-search-again');
  final _prefsNode = FocusNode(debugLabel: 'archive-stream-preferences');
  final _languageNode = FocusNode(debugLabel: 'archive-stream-language');
  final _sortNode = FocusNode(debugLabel: 'archive-stream-sort');
  final _streamScroll = ScrollController();

  /// The side panel's rows, by source key ('' = All sources).
  final Map<String, FocusNode> _sourceNodes = {};

  /// The stream the remote left for the panel: Left goes back to it.
  String? _lastStream;

  /// The preferences button was reached from the panel: Down goes back.
  bool _prefsOverPanel = false;

  /// The language and order of the list (kept for the next one).
  late ArchiveStreamListView _view;

  /// The language to show ('' = every one). Set before this list opened, it
  /// only takes hold ([_languageOn]) while the remote hasn't moved: nothing
  /// jumps away under it as the sources answer.
  late String _language;
  bool _languageOn = false;

  /// [_shown], made once per change: a title can have a thousand streams.
  List<ArchiveStreamOption>? _list;

  /// How many of them are in [_language]; 0 = none, so every one is listed.
  int _inLanguage = 0;

  /// Each stream's quality, read once.
  final Map<String, String?> _resolutions = {};
  late final int _viewer;
  String identity(ArchiveStreamOption o) =>
      '${o.source.key}|${o.stream.identity}';
  @override
  void initState() {
    super.initState();
    final storage = context.read<StorageService>();
    _viewer = storage.viewerGeneration;
    _view = ArchiveStreamListView.read(storage);
    _language = _view.wanted(storage);
    widget.session?.addListener(_changed);
    _merge();
    if (_quiet) {
      _listReadyTimer =
          Timer(const Duration(milliseconds: 700), () => _listReady = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAuto());
  }

  bool get current =>
      context.read<StorageService>().viewerGeneration == _viewer;
  void _merge() {
    final incoming = widget.session?.options ?? widget.options;
    final ids = incoming.map(identity).toSet();
    _visible.removeWhere((o) => !ids.contains(identity(o)));
    final known = _visible.map(identity).toSet();
    _visible.addAll(incoming.where((o) => known.add(identity(o))));
    _list = null;
  }

  void _changed() {
    if (!mounted) return;
    final wasEmpty = _visible.isEmpty;
    final at = _shown
        .map(identity)
        .where((id) => _nodes[id]?.hasFocus ?? false)
        .firstOrNull;
    setState(() {
      _merge();
      if (widget.session?.loading != true) _searching = false;
    });
    if (widget.session?.active == false) {
      if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
      return;
    }
    // The first streams came: when the remote was on Search again (gone
    // now) or on nothing, the first one takes it. A remote moved elsewhere
    // (a source chip) stays there.
    if (wasEmpty && _visible.isNotEmpty && !_quiet) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final focused = FocusManager.instance.primaryFocus;
        if (focused != null &&
            focused is! FocusScopeNode &&
            focused != _searchNode) {
          return;
        }
        final first = _shown.firstOrNull;
        if (first != null) _nodes[identity(first)]?.requestFocus();
      });
    } else if (at != null && !_quiet && (_rearranged || !_shows(at))) {
      // Streams that came in between the others moved the remote's row.
      final id = _interacted && _shows(at) ? at : null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _bringBack(id));
    }
    unawaited(_checkAuto());
  }

  bool _shows(String id) => _shown.any((o) => identity(o) == id);

  /// The list isn't just the add-ons' own: new streams go between the rest.
  bool get _rearranged =>
      _inLanguage > 0 || _view.sort != ArchiveStreamSort.source;

  /// The remote back on stream [id] (null = the first), wherever it is now.
  void _bringBack(String? id, [int tries = 6]) {
    if (!mounted || _shown.isEmpty) return;
    final list = _shown;
    final i = id == null ? 0 : list.indexWhere((o) => identity(o) == id);
    if (i < 0) return _bringBack(null, tries);
    final node = _nodes[identity(list[i])];
    if (_focus(node)) {
      Scrollable.ensureVisible(node!.context!, alignment: i == 0 ? 0 : 0.4);
      return;
    }
    if (tries == 0 || !_streamScroll.hasClients) return;
    // Not built there yet: about where it must be, then look again.
    _streamScroll.jumpTo(list.length < 2
        ? 0
        : _streamScroll.position.maxScrollExtent * i / (list.length - 1));
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _bringBack(id, tries - 1));
  }

  void _searchAgain() {
    final session = widget.session;
    if (session == null || !session.searchAgain()) return;
    setState(() => _searching = true);
  }

  Future<void> _checkAuto() async {
    if (_checked ||
        !mounted ||
        !current ||
        _interacted ||
        widget.autoSelect == null ||
        (widget.session != null &&
            !widget.session!.complete &&
            widget.settled?.call(widget.session!) != true)) {
      return;
    }
    _checked = true;
    final chosen = await widget.autoSelect!(List.of(_visible));
    if (!mounted || !current || _interacted) return;
    if (chosen != null) {
      Navigator.pop(context, chosen);
    } else {
      _showList();
    }
  }

  /// From the small bar to the list, the remote on its first stream.
  void _showList() {
    if (!_quiet) return;
    setState(() => _quiet = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final first = _shown.firstOrNull;
      _focus(first == null ? _searchNode : _nodes[identity(first)]);
    });
  }

  @override
  void dispose() {
    widget.session?.removeListener(_changed);
    _listReadyTimer?.cancel();
    for (final node in _nodes.values) {
      node.dispose();
    }
    for (final node in _sourceNodes.values) {
      node.dispose();
    }
    _searchNode.dispose();
    _prefsNode.dispose();
    _languageNode.dispose();
    _sortNode.dispose();
    _streamScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_quiet) return SafeArea(child: _starting());
    final options = _shown;
    return SafeArea(
        child: Listener(
            onPointerDown: (_) => _interacted = true,
            child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) {
                  // Not the release of the OK that opened the list: with a
                  // source that answers at once it landed here and kept the
                  // stream from starting by itself.
                  if (event is KeyDownEvent) _interacted = true;
                  return KeyEventResult.ignored;
                },
                child: LayoutBuilder(
                    builder: (context, box) =>
                        box.maxWidth >= ArchiveStreamPicker.wideFrom &&
                                box.hasBoundedHeight
                            ? _wide(context, box, options)
                            : _narrow(options)))));
  }

  /// [ArchiveStreamPicker.quiet]: what is starting, and the way to the list.
  Widget _starting() {
    final details = widget.details ?? '';
    return SizedBox(
        width: 560,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 10),
              child: Row(children: [
                const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5)),
                const SizedBox(width: 18),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(
                          widget.title == null
                              ? tr('Starting...')
                              : tr('Starting {name}…', {'name': widget.title!}),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w700)),
                      if (details.isNotEmpty)
                        Text(details,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 14, color: Colors.white70)),
                    ])),
              ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: TvMenuTile(
                  key: const ValueKey('archive-show-list'),
                  autofocus: true,
                  icon: Icons.list,
                  title: tr('Choose a stream'),
                  onTap: () {
                    if (!_listReady) return;
                    _interacted = true;
                    _showList();
                  })),
        ]));
  }

  Widget _narrow(List<ArchiveStreamOption> options) {
    final session = widget.session;
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
              child: Row(children: [
                Expanded(
                    child: Text(tr('Choose a stream'),
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w700))),
                _preferences(),
              ])),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Row(children: _listChips())),
          ..._notice(),
          if (session?.loading == true)
            const LinearProgressIndicator(minHeight: 2),
          if (session != null)
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: SizedBox(
                    height: 42,
                    child:
                        ListView(scrollDirection: Axis.horizontal, children: [
                      Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                              label: Text(tr('All')),
                              selected: _source == null,
                              onSelected: (_) => _pickSource(null))),
                      for (final e in session.statuses.entries)
                        Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                                selected: _source == e.key,
                                label: Text(
                                    '${session.names[e.key]} · ${switch (e.value) {
                                  ArchiveSourceStatus.loading => tr('Loading'),
                                  ArchiveSourceStatus.ready => tr('Ready'),
                                  ArchiveSourceStatus.empty =>
                                    session.leftOut[e.key]?.chip() ??
                                        tr('No streams'),
                                  ArchiveSourceStatus.failed => tr('Retry'),
                                }}'),
                                onSelected: (_) => _pickSource(e.key))),
                    ]))),
          Flexible(
              child: options.isEmpty
                  ? _nothingListed()
                  : ListView.builder(
                      // From its top with another language or order.
                      key: ValueKey('$_source $_languageOn $_language '
                          '${_view.sort.name}'),
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      itemCount: options.length,
                      itemBuilder: (_, i) => _streamTile(options[i], i))),
        ]);
  }

  /// The streams listed: all or the source picked, in the language and
  /// order set.
  List<ArchiveStreamOption> get _shown => _list ??= _listed();

  List<ArchiveStreamOption> _listed() {
    var list = _ofSource;
    _inLanguage = 0;
    if (_language.isNotEmpty && (_languageOn || !_interacted)) {
      final own = [
        for (final o in list)
          if (archiveStreamListedAs(o).contains(_language)) o
      ];
      _inLanguage = own.length;
      if (own.isNotEmpty) {
        _languageOn = true;
        list = own;
      }
    }
    return archiveStreamsSorted(list, _view.sort);
  }

  List<ArchiveStreamOption> get _ofSource => _visible
      .where((o) => _source == null || o.source.key == _source)
      .toList();

  /// Language and Sort, over the list.
  List<Widget> _listChips() {
    _list ??= _listed();
    return [
      GlassFilterChip(
          key: const ValueKey('archive-stream-language'),
          focusNode: _languageNode,
          icon: Icons.language,
          maxLabelWidth: 170,
          label: _languageOn
              ? '${archiveStreamLanguageName(_language)}  ·  $_inLanguage'
              : tr('Language'),
          selected: _languageOn,
          onSelect: _pickLanguage,
          onKey: (_) => KeyEventResult.ignored),
      const SizedBox(width: 8),
      GlassFilterChip(
          key: const ValueKey('archive-stream-sort'),
          focusNode: _sortNode,
          icon: Icons.sort,
          maxLabelWidth: 170,
          label: _view.sort == ArchiveStreamSort.source
              ? tr('Sort')
              : _view.sort.label,
          selected: _view.sort != ArchiveStreamSort.source,
          onSelect: _pickSort,
          onKey: (_) => KeyEventResult.ignored),
    ];
  }

  Future<void> _pickLanguage() => _pickView(
      tr('Language'),
      [
        ('', tr('Any language'), _ofSource.length),
        for (final (code, n) in archiveStreamLanguageCounts(_ofSource))
          (code, archiveStreamLanguageName(code), n),
      ],
      _languageOn ? _language : '',
      (code) {
        _language = code;
        _languageOn = code.isNotEmpty;
        return ArchiveStreamListView(language: code, sort: _view.sort);
      });

  Future<void> _pickSort() => _pickView(
      tr('Sort'),
      [for (final s in ArchiveStreamSort.values) (s, s.label, null)],
      _view.sort,
      (sort) => ArchiveStreamListView(language: _view.language, sort: sort));

  /// Asks for one of [choices] and shows (and keeps) the list as [set] says.
  Future<void> _pickView<T extends Object>(
      String title,
      List<(T, String, int?)> choices,
      T current,
      ArchiveStreamListView Function(T) set) async {
    _interacted = true;
    final picked = await showGlassMenu<T>(
        context: context,
        builder: (dialog) => SwallowHeldActivate(
            child: GlassMenuDialog(
                title: Text(title),
                maxWidth: 420,
                children: [
                  for (final (value, label, count) in choices)
                    TvDialogOption(
                        autofocus: value == current,
                        onPressed: () => Navigator.of(dialog).pop(value),
                        child: GlassMenuChoice(
                            label: label,
                            on: value == current,
                            detail: count == null ? null : '$count')),
                ])));
    if (!mounted || !this.current || picked == null || picked == current) {
      return;
    }
    _lastStream = null;
    setState(() {
      _view = set(picked);
      _list = null;
    });
    if (_streamScroll.hasClients) _streamScroll.jumpTo(0);
    await _view.save(context.read<StorageService>());
  }

  /// OK on a source: lists its streams only (null = all).
  void _pickSource(String? key) {
    _interacted = true;
    final session = widget.session;
    final status = session?.statuses[key];
    // Failed or nothing found: ask it again (showing its empty list helped
    // nobody).
    if (key != null &&
        (status == ArchiveSourceStatus.failed ||
            status == ArchiveSourceStatus.empty)) {
      unawaited(session!.retrySource?.call(key));
      return;
    }
    if (_source == key) return;
    _lastStream = null;
    setState(() {
      _source = key;
      _list = null;
    });
    if (_streamScroll.hasClients) _streamScroll.jumpTo(0);
  }

  Widget _preferences() => IconButton(
      focusNode: _prefsNode,
      tooltip: tr('Playback preferences'),
      icon: const Icon(Icons.tune),
      onPressed: () async {
        _interacted = true;
        await showArchivePlaybackSettings(context);
      });

  List<Widget> _notice() => [
        if (widget.notice case final notice?)
          ValueListenableBuilder<String?>(
              valueListenable: notice,
              builder: (_, text, __) => text == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                      child: Text(text,
                          style: const TextStyle(
                              fontSize: 15, color: Color(0xFFFFC107))))),
      ];

  Widget _nothingListed() {
    final session = widget.session;
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(32, 24, 32, 16),
              child: Text(session?.loading == true
                  ? tr('Looking for streams…')
                  : onlySkippedMessage(session) ??
                      tr('No playable stream for this title.'))),
          // Search again: focused, so OK is all it takes with a remote.
          if (_searching || session?.canSearchAgain == true)
            Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                child: TvMenuTile(
                    key: const ValueKey('archive-search-again'),
                    focusNode: _searchNode,
                    autofocus: true,
                    icon: Icons.refresh,
                    title: tr('Search again'),
                    subtitle: tr('Slow add-ons often answer the second time.'),
                    onTap: _searchAgain)),
        ]);
  }

  Widget _streamTile(ArchiveStreamOption o, int i) {
    final id = identity(o);
    final size = archiveStreamBytes(o);
    final details = [
      o.source.name,
      if (size > 0) '${(size / 1000000000).toStringAsFixed(1)} GB',
      if (o.stream.subtitles.isNotEmpty)
        '${o.stream.subtitles.length} ${tr('subtitles')}'
    ];
    return TvMenuTile(
        key: ValueKey(id),
        focusNode: _nodes.putIfAbsent(
            id, () => FocusNode(debugLabel: 'archive-stream')),
        autofocus: i == 0 && !_interacted,
        icon: Icons.play_circle_outline,
        title: archiveStreamLabel(
            o.stream.name ?? o.stream.title ?? tr('Stream {n}', {'n': i + 1})),
        titleMaxLines: 2,
        badges: StreamBadgeRow(option: o),
        subtitle: [
          details.join(' · '),
          if (o.stream.title != null && o.stream.name != null)
            archiveStreamLabel(o.stream.title!)
        ].join('\n'),
        onTap: () {
          _interacted = true;
          if (current) {
            Navigator.pop(context, o);
          }
        });
  }

  // ------------------------------------------------ wide: streams | sources

  /// The panel's sources under All. Without a search (the next episode's
  /// list) they are read off the streams.
  Map<String, (String, ArchiveSourceStatus)> get _sources {
    final session = widget.session;
    if (session == null) {
      return {
        for (final o in _visible)
          o.source.key: (o.source.name, ArchiveSourceStatus.ready),
      };
    }
    return {
      for (final e in session.statuses.entries)
        e.key: (session.names[e.key] ?? '', e.value),
    };
  }

  FocusNode _sourceNode(String key) => _sourceNodes.putIfAbsent(
      key, () => FocusNode(debugLabel: 'archive-source'));

  /// Moves the remote only onto what is on screen (CLAUDE.md §10: a request
  /// on a node that isn't built lands minutes later).
  static bool _focus(FocusNode? node) {
    if (!(node?.context?.mounted ?? false)) return false;
    node!.requestFocus();
    return true;
  }

  /// Explicit arrows (CLAUDE.md §10): Flutter's own search for the nearest
  /// row goes from the last stream into the panel, or the other way.
  void _arrow(int dx, int dy) {
    // The shortcuts take the arrows before build's key watcher sees them:
    // a stream started by itself under a viewer walking the list.
    _interacted = true;
    final streams = _shown;
    final stream =
        streams.indexWhere((o) => _nodes[identity(o)]?.hasFocus ?? false);
    final keys = ['', ..._sources.keys];
    final source = keys.indexWhere((k) => _sourceNodes[k]?.hasFocus ?? false);
    final header = [_languageNode, _sortNode, _prefsNode];
    if (stream >= 0) _lastStream = identity(streams[stream]);
    if (stream >= 0 || _searchNode.hasFocus) {
      if (dx > 0) {
        if (!_focus(_sourceNodes[_source ?? ''])) _focus(_sourceNodes['']);
      } else if (dy < 0 && stream <= 0) {
        _focus(_languageNode);
      } else if (dy != 0 && stream >= 0 && stream + dy < streams.length) {
        _focus(_nodes[identity(streams[stream + dy])]);
      }
    } else if (source >= 0) {
      if (dx < 0) {
        _focusStreams(streams);
      } else if (dy < 0 && source == 0) {
        _prefsOverPanel = true;
        _focus(_prefsNode);
      } else if (dy != 0 && source + dy < keys.length) {
        _focus(_sourceNodes[keys[source + dy]]);
      }
    } else if (header.indexWhere((n) => n.hasFocus) case final at
        when at >= 0) {
      if (dx != 0 && at + dx >= 0 && at + dx < header.length) {
        _prefsOverPanel = false;
        _focus(header[at + dx]);
      } else if (dy > 0 &&
          (_prefsOverPanel && header[at] == _prefsNode ||
              !_focusStreams(streams))) {
        _focus(_sourceNodes['']);
      }
    } else {
      FocusManager.instance.primaryFocus?.focusInDirection(dx > 0
          ? TraversalDirection.right
          : dx < 0
              ? TraversalDirection.left
              : dy > 0
                  ? TraversalDirection.down
                  : TraversalDirection.up);
    }
  }

  /// The stream the remote left, else the first one, else Search again.
  bool _focusStreams(List<ArchiveStreamOption> streams) =>
      (streams.any((o) => identity(o) == _lastStream) &&
          _focus(_nodes[_lastStream])) ||
      streams.any((o) => _focus(_nodes[identity(o)])) ||
      _focus(_searchNode);

  Widget _wide(BuildContext context, BoxConstraints box,
      List<ArchiveStreamOption> options) {
    final sources = _sources;
    final checked =
        sources.values.where((s) => s.$2 != ArchiveSourceStatus.loading).length;
    final done = checked == sources.length && _visible.isNotEmpty;
    final found = <String, int>{};
    for (final o in _visible) {
      found[o.source.key] = (found[o.source.key] ?? 0) + 1;
    }
    return SizedBox(
        // Its full height from the start: nothing moves as streams come in.
        height: box.maxHeight,
        child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _arrow(0, -1),
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _arrow(0, 1),
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                  _arrow(-1, 0),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  _arrow(1, 0),
            },
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 12, 4),
                      child: Row(children: [
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text.rich(
                                  TextSpan(children: [
                                    TextSpan(
                                        text: widget.title ??
                                            tr('Choose a stream')),
                                    if (widget.details case final line?
                                        when line.isNotEmpty)
                                      TextSpan(
                                          text: '   $line',
                                          style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w400,
                                              color: Colors.white60)),
                                  ]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 2),
                              Text(
                                  [
                                    if (widget.title != null)
                                      tr('Choose a stream'),
                                    tr('{n} found', {'n': _visible.length}),
                                    tr('{done} of {total} sources checked', {
                                      'done': checked,
                                      'total': sources.length
                                    }),
                                  ].join('  ·  '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: done
                                          ? const Color(0xFF7DCEA0)
                                          : Colors.white60)),
                            ])),
                        const SizedBox(width: 12),
                        ..._listChips(),
                        const SizedBox(width: 4),
                        _preferences(),
                      ])),
                  ..._notice(),
                  SizedBox(
                      height: 2,
                      child: widget.session?.loading == true
                          ? const LinearProgressIndicator(minHeight: 2)
                          : const ColoredBox(color: Colors.white10)),
                  Expanded(
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                        Expanded(
                            child: options.isEmpty
                                ? SingleChildScrollView(child: _nothingListed())
                                : ListView.builder(
                                    controller: _streamScroll,
                                    padding: const EdgeInsets.fromLTRB(
                                        12, 10, 6, 16),
                                    itemCount: options.length,
                                    itemBuilder: (_, i) => Padding(
                                        key: ValueKey(identity(options[i])),
                                        padding:
                                            const EdgeInsets.only(bottom: 6),
                                        child: DecoratedBox(
                                            decoration: BoxDecoration(
                                                color: Colors.white
                                                    .withValues(alpha: 0.045),
                                                borderRadius:
                                                    BorderRadius.circular(8)),
                                            child:
                                                _streamTile(options[i], i))))),
                        SizedBox(
                            width: 268,
                            child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(6, 10, 12, 16),
                                child: ArchiveSourcePanel(
                                    entries: [
                                      ArchiveSourceEntry(
                                          key: '',
                                          name: tr('All sources'),
                                          status: ArchiveSourceStatus.ready,
                                          count: _visible.length,
                                          node: _sourceNode('')),
                                      for (final MapEntry(
                                            :key,
                                            value: (name, status)
                                          ) in sources.entries)
                                        ArchiveSourceEntry(
                                            key: key,
                                            name: name,
                                            status: status,
                                            count: found[key] ?? 0,
                                            leftOut: widget
                                                .session?.leftOut[key]
                                                ?.chip(),
                                            node: _sourceNode(key)),
                                    ],
                                    selected: _source ?? '',
                                    counts: ArchiveStreamCounts([
                                      for (final o in options)
                                        _resolutions.putIfAbsent(identity(o),
                                            () => archiveStreamResolution(o)),
                                    ]),
                                    onPick: (key) => _pickSource(
                                        key.isEmpty ? null : key)))),
                      ])),
                ])));
  }
}
