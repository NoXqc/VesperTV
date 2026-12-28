// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/playlist_profile.dart';
import '../../services/playlist_like.dart';
import '../../services/playlist_manager.dart';
import '../../utils/like_problem_text.dart';
import '../../utils/time_format.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/settings_scaffold.dart';

/// Playlist Manager > a playlist > Organize like another playlist: pick the
/// playlist to follow, see what was found, then do it in one go. Undo puts
/// everything back ([PlaylistManagerLike]).
class PlaylistLikeScreen extends StatefulWidget {
  const PlaylistLikeScreen({super.key, required this.playlistId});

  /// The playlist that changes.
  final String playlistId;

  @override
  State<PlaylistLikeScreen> createState() => _PlaylistLikeScreenState();
}

class _PlaylistLikeScreenState extends State<PlaylistLikeScreen> {
  late final PlaylistManager _playlists = context.read<PlaylistManager>();
  late final List<PlaylistProfile> _models =
      _playlists.likeModels(widget.playlistId);
  String? _model;
  bool _comparing = false;
  LikePreview? _preview;
  String? _error;
  String? _done;
  LikeUndo? _undo;

  bool _live = true, _movies = true, _shows = true, _hideRest = true;
  final _undoNode = FocusNode(debugLabel: 'like-undo');
  final _pickNode = FocusNode(debugLabel: 'like-pick');

  String get _name => _playlists.playlistNameFor(widget.playlistId);
  String get _modelName =>
      _model == null ? '' : _playlists.playlistNameFor(_model!);

  @override
  void initState() {
    super.initState();
    unawaited(_readUndo());
    if (_models.length == 1) unawaited(_compare(_models.single.id));
  }

  @override
  void dispose() {
    _undoNode.dispose();
    _pickNode.dispose();
    super.dispose();
  }

  Future<void> _readUndo() async {
    final undo = await _playlists.likeUndoOf(widget.playlistId);
    if (mounted) setState(() => _undo = undo);
  }

  Future<void> _compare(String model) async {
    if (_comparing) return;
    setState(() {
      _model = model;
      _comparing = true;
      _preview = null;
      _error = null;
      _done = null;
    });
    LikePreview? preview;
    String? error;
    try {
      preview = await _playlists.previewLike(model, widget.playlistId);
    } on LikeException catch (e) {
      error = likeProblemText(e.problem);
    } catch (e) {
      debugPrint('PlaylistLike: not compared: $e');
      error = likeProblemText(LikeProblem.empty);
    }
    if (!mounted) return;
    setState(() {
      _comparing = false;
      _preview = preview;
      _error = error;
      _live = preview?.live != null;
      _movies = preview?.movies != null;
      _shows = preview?.shows != null;
      // Two different line-ups: hiding what the other doesn't have would
      // hide nearly everything.
      _hideRest = !(preview?.live?.clean.poor ?? false);
    });
  }

  LikePreview? get _picked =>
      _preview?.only(live: _live, movies: _movies, shows: _shows);

  /// [work] behind a small window that Back can't close half-way.
  Future<bool> _behind(Future<void> Function() work) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(
                width: 28, height: 28, child: CircularProgressIndicator()),
            const SizedBox(width: 20),
            Flexible(child: Text(tr('Organizing…'))),
          ]),
        ),
      ),
    ));
    // The window is up before the work holds the screen.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    try {
      await work();
      return true;
    } on LikeException catch (e) {
      _error = likeProblemText(e.problem);
      return false;
    } finally {
      navigator.pop();
    }
  }

  Future<void> _apply() async {
    final preview = _picked;
    if (preview == null || preview.isEmpty) return;
    final ok =
        await _behind(() => _playlists.applyLike(preview, hideRest: _hideRest));
    if (!mounted) return;
    final undo = await _playlists.likeUndoOf(widget.playlistId);
    if (!mounted) return;
    setState(() {
      if (ok) {
        _done = tr('{name} is organized like {other} now.',
            {'name': _name, 'other': _modelName});
        _preview = null;
      }
      _undo = undo;
    });
    _focus(_undoNode);
  }

  Future<void> _takeBack() async {
    var back = false;
    await _behind(
        () async => back = await _playlists.undoLike(widget.playlistId));
    if (!mounted) return;
    setState(() {
      _preview = null;
      _undo = null;
      _done = back ? tr('{name} is back as it was.', {'name': _name}) : null;
    });
    _focus(_pickNode);
  }

  static String _categories(LikeCategoryPlan plan) => [
        tr('{found} of {count} categories found',
            {'found': plan.found, 'count': plan.wanted}),
        if (plan.hidden > 0)
          tr('{count} will be hidden', {'count': plan.hidden}),
      ].join(' · ');

  void _focus(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (node.context?.mounted ?? false)) node.requestFocus();
      });

  void _open(String title, List<(String, String?)> rows) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => _LikeListScreen(title: title, rows: rows)));

  @override
  Widget build(BuildContext context) => withTvThemeIfNeeded(
        context,
        (context) => SettingsScaffold(
          title: tr('Organize like another playlist'),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: _body(context),
          ),
        ),
      );

  List<Widget> _body(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final live = _preview?.livePlan(_hideRest);
    final movies = _preview?.moviePlan(_hideRest);
    final shows = _preview?.showPlan(_hideRest);
    final hides = (_live ? live?.hidden ?? 0 : 0);
    final undo = _undo;
    Widget header(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
          child: Text(title, style: text.titleSmall),
        );
    Widget part(String title, bool value, String found,
            ValueChanged<bool?> onChanged) =>
        CheckboxListTile(
          value: value,
          onChanged: onChanged,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(title),
          subtitle: Text(found),
        );
    Widget list(
            String title, int count, List<(String, String?)> Function() rows,
            {String? subtitle}) =>
        ListTile(
          title: Text('$title ($count)'),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(title, rows()),
        );
    final missing = [
      if (_live && live != null) ...[
        for (final m in live.missing) (m.name, m.group),
        for (final e in live.missingSlots.entries)
          (e.key, tr('{count} event channels', {'count': e.value})),
      ],
      if (_movies && movies != null)
        for (final m in movies.missing) (m, tr('Movies')),
      if (_shows && shows != null)
        for (final m in shows.missing) (m, tr('TV Shows')),
    ];
    final onlyHere = [
      if (_live && live != null)
        for (final g in live.leftGroups.entries)
          (g.key, tr('{count} channels', {'count': g.value})),
      if (_movies && movies != null)
        for (final m in movies.left) (m, tr('Movies')),
      if (_shows && shows != null)
        for (final m in shows.left) (m, tr('TV Shows')),
    ];

    return [
      Text(
        tr('{name} takes the group names, channel names, order and hidden items of the playlist you pick. Nothing changes at your provider, and you can undo it.',
            {'name': _name}),
        style: text.bodyMedium,
      ),
      if (_done != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_done!, style: text.titleMedium),
        ),
      header(tr('Organize it like')),
      if (_models.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Text(likeProblemText(LikeProblem.off)),
        ),
      for (final (i, p) in _models.indexed)
        ListTile(
          focusNode: i == 0 ? _pickNode : null,
          autofocus: i == 0,
          leading: Icon(_model == p.id
              ? Icons.radio_button_checked
              : Icons.radio_button_unchecked),
          title: Text(p.name),
          onTap: () => _compare(p.id),
        ),
      if (_comparing)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const SizedBox(
                width: 24, height: 24, child: CircularProgressIndicator()),
            const SizedBox(width: 16),
            Expanded(child: Text(tr('Comparing the two playlists…'))),
          ]),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_error!),
        ),
      if (_preview != null) ...[
        const Divider(),
        if (!_hideRest && (live?.poor ?? false))
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: Text(tr(
                'Few of these channels were found, so hiding the rest is off. Turn it on to keep only what was found.')),
          ),
        if (live != null)
          part(
              tr('Live TV'),
              _live,
              [
                tr('{found} of {count} channels found',
                    {'found': live.found, 'count': live.wanted}),
                if (live.slots > 0)
                  tr('{found} of {count} event channels',
                      {'found': live.slotsFound, 'count': live.slots}),
              ].join(' · '),
              (v) => setState(() => _live = v ?? false)),
        if (movies != null)
          part(tr('Movies'), _movies, _categories(movies),
              (v) => setState(() => _movies = v ?? false)),
        if (shows != null)
          part(tr('TV Shows'), _shows, _categories(shows),
              (v) => setState(() => _shows = v ?? false)),
        SwitchListTile(
          value: _hideRest,
          onChanged: (v) => setState(() => _hideRest = v),
          title:
              Text(tr('Hide what {name} doesn\'t have', {'name': _modelName})),
          subtitle: Text(_hideRest
              ? tr('{count} channels will be hidden', {'count': hides})
              : tr('It stays, after the rest')),
        ),
        if (missing.isNotEmpty)
          list(tr('Not found in {name}', {'name': _name}), missing.length,
              () => missing,
              subtitle: tr(
                  'An AI app connected to VesperTV can recognize more: ask it to organize {name} like {other}.',
                  {'name': _name, 'other': _modelName})),
        if (_live && live != null && live.loose.isNotEmpty)
          list(tr('Names that differ a little'), live.loose.length,
              () => [for (final p in live.loose) (p.a, '← ${p.b}')],
              subtitle: tr('Taken for the same channel')),
        if (onlyHere.isNotEmpty)
          list(tr('Only in {name}', {'name': _name}), onlyHere.length,
              () => onlyHere),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            icon: const Icon(Icons.auto_fix_high),
            label: Text(tr('Organize {name}', {'name': _name})),
            onPressed: _picked?.isEmpty ?? true ? null : _apply,
          ),
        ),
      ],
      if (undo != null) ...[
        const Divider(),
        ListTile(
          focusNode: _undoNode,
          leading: const Icon(Icons.undo),
          title: Text(tr('Put {name} back as it was', {'name': _name})),
          subtitle: Text(tr(
              'Organized like {other}, {date}. What you changed on it since goes too.',
              {'other': undo.model, 'date': TimeFormat.dateTime(undo.at)})),
          onTap: _takeBack,
        ),
      ],
    ];
  }
}

/// Names to look through with the remote: every row takes the focus.
class _LikeListScreen extends StatelessWidget {
  const _LikeListScreen({required this.title, required this.rows});

  final String title;
  final List<(String, String?)> rows;

  @override
  Widget build(BuildContext context) => withTvThemeIfNeeded(
        context,
        (context) => SettingsScaffold(
          title: '$title (${rows.length})',
          body: ListView.builder(
            padding: const EdgeInsets.all(8),
            itemCount: rows.length,
            itemBuilder: (context, i) => ListTile(
              autofocus: i == 0,
              dense: true,
              title: Text(rows[i].$1),
              subtitle: rows[i].$2 == null ? null : Text(rows[i].$2!),
              onTap: () {},
            ),
          ),
        ),
      );
}
