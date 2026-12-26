// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../models/cyberpunk_palette.dart' show vesperGold;
import '../../services/family_photos/family_photo.dart';
import '../../services/family_photos/family_post.dart';
import '../../services/play_on_tv/play_on_tv_protocol.dart'
    show randomPlayOnTvId;
import '../../widgets/glass_menu.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_dialog_option.dart';
import '../../widgets/tv_text_field_gate.dart';
import 'family_code_screen.dart';
import 'family_photo_maker.dart';
import 'family_photo_picker.dart';
import 'family_ui.dart';

/// A phone sends photos to a TV (Phone.html): the photo, a few words, which
/// TVs, Send; under it what was sent and where it is.
class SendPhotoScreen extends StatefulWidget {
  const SendPhotoScreen({
    super.key,
    required this.post,
    this.pick = FamilyPhotoPicker.pick,
    this.make = FamilyPhotoMaker.fromFile,
  });

  final FamilyPhotoPost post;

  /// Tests: no system picker, no engine.
  final Future<List<PickedPhoto>> Function() pick;
  final Future<Uint8List?> Function(String path) make;

  @override
  State<SendPhotoScreen> createState() => _SendPhotoScreenState();
}

/// A chosen photo while it is made ready: [jpeg] once it can be sent.
class _Chosen {
  _Chosen(this.file);
  final PickedPhoto file;
  Uint8List? jpeg;
}

class _SendPhotoScreenState extends State<SendPhotoScreen> {
  final _words = TextEditingController();
  final _wordsNode = FocusNode(debugLabel: 'family-words');
  final _chosen = <_Chosen>[];
  Set<String>? _to;
  bool _picking = false, _sending = false, _gone = false;

  FamilyPhotoPost get _post => widget.post;

  @override
  void initState() {
    super.initState();
    _post.addListener(_changed);
    _post.watched = true;
    unawaited(_post.lookForTvs());
    // Whatever waited on this phone gets another try while it is in hand.
    if (_post.posted.any((p) => p.state == FamilyPostState.waiting)) {
      unawaited(_post.retry());
    }
  }

  @override
  void dispose() {
    _gone = true;
    _post.watched = false;
    _post.removeListener(_changed);
    for (final c in _chosen) {
      unawaited(c.file.done());
    }
    _words.dispose();
    _wordsNode.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Where it goes: what the viewer ticked, else the TVs the last photo went
  /// to, else the only one there is.
  Set<String> get _picked {
    final here = {for (final t in _post.tvs) t.key};
    final to = _to;
    if (to != null) return to.intersection(here);
    final last = _post.posted.firstOrNull;
    if (last != null) {
      final before = {
        for (final p in _post.posted)
          if (p.photoId == last.photoId) p.tvKey,
      }.intersection(here);
      if (before.isNotEmpty) return before;
    }
    final known = _post.tvs.where((t) => t.known).toList();
    return known.length == 1 ? {known.first.key} : const {};
  }

  void _say(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.clearSnackBars();
    messenger?.showSnackBar(SnackBar(content: Text(text)));
  }

  // ------------------------------------------------------------------- photos

  Future<void> _choose() async {
    if (_picking || _sending) return;
    _picking = true;
    try {
      final files = await widget.pick();
      if (_gone) {
        for (final f in files) {
          unawaited(f.done());
        }
        return;
      }
      if (files.isEmpty) return;
      final added = [for (final f in files) _Chosen(f)];
      setState(() => _chosen.addAll(added));
      // One after the other: twenty at once is a lot of memory for a phone.
      var bad = 0;
      for (final c in added) {
        if (_gone || !_chosen.contains(c)) continue;
        final jpeg = await widget.make(c.file.path);
        await c.file.done();
        if (_gone) return;
        setState(() {
          c.jpeg = jpeg;
          if (jpeg == null) _chosen.remove(c);
        });
        if (jpeg == null) bad++;
      }
      if (bad > 0 && mounted) {
        _say(trPlural(
            bad, 'This photo can\'t be read.', '{n} photos can\'t be read.'));
      }
    } on NoPhotoPicker {
      if (mounted) {
        _say(tr('There is no way to choose a photo on this device.'));
      }
    } catch (e) {
      debugPrint('FamilyPhotos: picking failed (${e.runtimeType})');
      if (mounted) _say(tr('This photo can\'t be read.'));
    } finally {
      _picking = false;
    }
  }

  bool get _ready =>
      _chosen.isNotEmpty &&
      _chosen.every((c) => c.jpeg != null) &&
      _picked.isNotEmpty &&
      !_sending;

  Future<void> _send() async {
    if (!_ready) return;
    // "Pixel 9 sent you a photo": who is that? Asked once.
    if (!_post.named && !await _rename()) return;
    if (!mounted || !_ready) return;
    final to = _picked, words = _words.text.trim();
    FocusScope.of(context).unfocus();
    var push = false;
    if (_chosen.length > 1) {
      setState(() => _sending = true);
      final all = await _fits(to, _chosen.length);
      if (_gone) return;
      setState(() => _sending = false);
      if (all == null) return;
      push = all.push;
      if (all.first < _chosen.length) {
        setState(() => _chosen.removeRange(all.first, _chosen.length));
      }
    }
    final photos = [for (final c in _chosen) c.jpeg!];
    final batch = photos.length > 1
        ? FamilyBatch(randomPlayOnTvId(), photos.length, push: push)
        : null;
    setState(() => _sending = true);
    var left = photos.length;
    try {
      // The last one first: they arrive one by one and the newest is on top
      // of the album, so there they stand in the order they were chosen.
      for (final jpeg in photos.reversed) {
        await _post.send(jpeg, words: words, to: to, batch: batch);
        left--;
      }
    } catch (e) {
      debugPrint('FamilyPhotos: not saved for sending (${e.runtimeType})');
    }
    if (_gone) return;
    setState(() {
      _sending = false;
      // What was handed over is gone from here; the rest can be tried again.
      _chosen.removeRange(left, _chosen.length);
      if (left == 0) {
        _words.clear();
        _to = to;
      }
    });
    if (left > 0) {
      _say(tr('This phone could not save the photo. Is it full?'));
    }
  }

  /// Many photos: do they fit in the albums they go to? Older ones never
  /// leave for them without a yes. How many of them go then; null = none.
  Future<({int first, bool push})?> _fits(Set<String> to, int count) async {
    final rooms = await _post.roomOn(to);
    if (!mounted) return null;
    final least = rooms.entries.fold<MapEntry<String, int>?>(
        null, (a, b) => a == null || b.value < a.value ? b : a);
    if (least == null || least.value >= count) {
      return (first: count, push: false);
    }
    final room = least.value;
    final tv = _post.tvs.where((t) => t.key == least.key).firstOrNull?.name;
    return showGlassMenu<({int first, bool push})>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 420,
        title: Text(room == 0
            ? tr('{tv}: the album there is full', {'tv': tv ?? 'TV'})
            : trPlural(room, '{tv}: {n} more photo fits there',
                '{tv}: {n} more photos fit there', {'tv': tv ?? 'TV'})),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Text(
              trPlural(
                  count - room,
                  'To send all of them, the oldest photo without a heart leaves that TV for good.',
                  'To send all of them, the {n} oldest photos without a heart leave that TV for good.'),
              style: const TextStyle(color: Colors.white70),
            ),
          ),
          if (room > 0)
            TvDialogOption(
              autofocus: true,
              onPressed: () =>
                  Navigator.of(context).pop((first: room, push: false)),
              child: Text(trPlural(
                  room, 'Send only the first one', 'Send only the first {n}')),
            ),
          TvDialogOption(
            onPressed: () =>
                Navigator.of(context).pop((first: count, push: true)),
            child: Text(tr('Send all {n}', {'n': count})),
          ),
          TvDialogOption(
            autofocus: room == 0,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------- TVs

  void _tick(String key) => setState(() {
        final to = {..._picked};
        if (!to.remove(key)) {
          to.add(key);
        }
        _to = to;
      });

  Future<void> _code() async {
    // Their TV asks "Let Anna send photos to this TV?".
    if (!_post.named && !await _rename()) return;
    if (!mounted) return;
    final key = {for (final t in _post.tvs) t.key}, before = _picked;
    final joined = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: const RouteSettings(name: 'family-code'),
        builder: (_) => FamilyCodeScreen(post: _post),
      ),
    );
    if (joined != true || !mounted) return;
    // The TV that has just said yes is the one they want.
    final fresh = [
      for (final t in _post.tvs)
        if (!key.contains(t.key)) t,
    ];
    if (fresh.isEmpty) return;
    setState(() => _to = {...before, for (final t in fresh) t.key});
    _say(tr('You can send to {tv} now.', {'tv': fresh.first.name}));
  }

  /// Held: a TV let in with a code can be forgotten again.
  Future<void> _more(FamilyTv tv) async {
    if (tv.own || !tv.known) return;
    final leave = await showGlassMenu<bool>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 420,
        title: Text(tv.name),
        children: [
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Stop sending to this TV')),
          ),
          TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (leave == true) await _post.leave(tv.key);
  }

  /// False: closed without Save.
  Future<bool> _rename() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(name: _post.name),
    );
    if (name == null) return false;
    await _post.setName(name.isEmpty ? _post.name : name);
    return true;
  }

  // -------------------------------------------------------------------- sent

  /// Takes a photo off the list; one that hasn't arrived isn't sent then.
  Future<void> _forget(List<FamilyPosted> photo) async {
    final under = photo.any((p) =>
        p.state == FamilyPostState.waiting ||
        p.state == FamilyPostState.sending ||
        p.state == FamilyPostState.asking);
    if (under) {
      final yes = await showGlassMenu<bool>(
        context: context,
        builder: (context) => GlassMenuDialog(
          maxWidth: 420,
          title: Text(tr('It hasn\'t arrived everywhere yet.')),
          children: [
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('Keep sending')),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(tr('Don\'t send it')),
            ),
          ],
        ),
      );
      if (yes != true) return;
    }
    for (final p in photo) {
      await _post.forget(p.id);
    }
  }

  // ----------------------------------------------------------------- drawing

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // A phone on its side, a tablet, a computer: the photo beside the TVs.
    final wide = size.width >= 680;
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.8,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          const RepaintBoundary(child: SettingsBackdrop()),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 1100 : 560),
                child: Column(children: [
                  _title(context),
                  Expanded(
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _scroll([
                                  _photo(math.max(150, size.height * 0.45)),
                                  _wordsField(),
                                  _from(context),
                                ]),
                              ),
                              Expanded(
                                child: Column(children: [
                                  Expanded(
                                    child: _scroll([
                                      _tvs(context),
                                      ..._sent(context),
                                    ]),
                                  ),
                                  _bar(context,
                                      small: typing || size.height < 480),
                                ]),
                              ),
                            ],
                          )
                        : _scroll([
                            _photo(212),
                            _wordsField(),
                            _from(context),
                            _tvs(context),
                            ..._sent(context),
                          ]),
                  ),
                  if (!wide) _bar(context, small: typing),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _scroll(List<Widget> children) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          for (final (i, c) in children.indexed)
            Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 18), child: c),
        ],
      );

  Widget _title(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 20, 8),
        child: Row(children: [
          IconButton(
            tooltip: tr('Back'),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back, color: familyText),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr('Send photos'),
              style: const TextStyle(
                  fontSize: 23, fontWeight: FontWeight.w700, color: familyText),
            ),
          ),
        ]),
      );

  // --- the photo

  Widget _photo(double height) {
    if (_chosen.isEmpty) return _choosePhoto(height);
    if (_chosen.length == 1) return _onePhoto(_chosen.single, height);
    return SizedBox(
      height: height,
      child: Row(children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _chosen.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) => AspectRatio(
                aspectRatio: 0.75,
                child: _onePhoto(_chosen[i], height),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(width: 56, height: height, child: _add()),
      ]),
    );
  }

  Widget _choosePhoto(double height) => Material(
        color: familyBox,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: familyLine, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(_choose()),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_photo_alternate_outlined,
                      size: 44, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(height: 12),
                  Text(
                    tr('Choose photos'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: familyText),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('Up to {n} at once', {'n': FamilyPhotoPicker.most}),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 14, height: 1.35, color: familyMuted),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _add() => Material(
        color: familyBox,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: familyLine, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(_choose()),
          child: Center(
            child: Icon(Icons.add,
                size: 32,
                color: Theme.of(context).colorScheme.primary,
                semanticLabel: tr('Choose photos')),
          ),
        ),
      );

  Widget _onePhoto(_Chosen c, double height) {
    final jpeg = c.jpeg;
    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: familyBox),
          if (jpeg == null)
            const Center(child: CircularProgressIndicator())
          else
            LayoutBuilder(
              builder: (context, box) => Image.memory(
                jpeg,
                fit: BoxFit.cover,
                cacheWidth:
                    (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                gaplessPlayback: true,
                semanticLabel: tr('Photo'),
              ),
            ),
          Positioned(
            right: 8,
            top: 8,
            child: Row(children: [
              if (_chosen.length == 1)
                _round(
                    Icons.add, tr('Choose photos'), () => unawaited(_choose())),
              const SizedBox(width: 8),
              _round(Icons.close, tr('Remove'), () {
                setState(() => _chosen.remove(c));
              }),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _round(IconData icon, String name, VoidCallback onTap) => IconButton(
        tooltip: name,
        onPressed: _sending ? null : onTap,
        style: IconButton.styleFrom(
          backgroundColor: const Color(0xB308080A),
          minimumSize: const Size(40, 40),
        ),
        icon: Icon(icon, size: 20, color: familyText),
      );

  // --- words and name

  Widget _wordsField() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('A few words, if you like'),
              style: const TextStyle(fontSize: 14, color: familyMuted)),
          const SizedBox(height: 7),
          TvTextFieldGate(
            focusNode: _wordsNode,
            builder: (context, readOnly) => TextField(
              controller: _words,
              focusNode: _wordsNode,
              readOnly: readOnly,
              enabled: !_sending,
              maxLines: 3,
              minLines: 1,
              maxLength: FamilyPhoto.maxWords,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              style: const TextStyle(fontSize: 16, color: familyText),
              decoration: _field(context, readOnly),
            ),
          ),
        ],
      );

  Widget _from(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
        onPressed: () => unawaited(_rename()),
        style: TextButton.styleFrom(
          foregroundColor: familyText,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        ),
        icon: Icon(Icons.edit_outlined, size: 18, color: accent),
        label: Text(tr('From {name}', {'name': _post.name}),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16)),
      ),
    );
  }

  // --- the TVs

  Widget _tvs(BuildContext context) {
    final picked = _picked, tvs = _post.tvs;
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
            child: Text(tr('Which TV?'),
                style: const TextStyle(fontSize: 14, color: familyMuted)),
          ),
          if (_post.looking)
            const SizedBox.square(
                dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
          else
            IconButton(
              tooltip: tr('Look again'),
              visualDensity: VisualDensity.compact,
              onPressed: () => unawaited(_post.lookForTvs()),
              icon: const Icon(Icons.refresh, size: 20, color: familyMuted),
            ),
        ]),
        for (final tv in tvs)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _TvCard(
              tv: tv,
              on: picked.contains(tv.key),
              onTap: () => _tick(tv.key),
              onHold: tv.own || !tv.known ? null : () => unawaited(_more(tv)),
            ),
          ),
        if (tvs.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _post.looking
                  ? tr('Looking for your TVs…')
                  : tr(
                      'No TV found. On the TV, turn on {where} and leave VesperTV open, on the same Wi-Fi as this phone.',
                      {
                          'where': '${tr('Settings')} > '
                              '${tr('Backup & devices')} > '
                              '${tr('Family photos')}'
                        }),
              style:
                  const TextStyle(fontSize: 15, height: 1.4, color: familySoft),
            ),
          ),
        const SizedBox(height: 6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => unawaited(_code()),
            style: TextButton.styleFrom(
              foregroundColor: familyText,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            ),
            icon: Icon(Icons.pin_outlined, size: 20, color: accent),
            label: Text(tr('Send to someone else\'s TV'),
                style: const TextStyle(fontSize: 16)),
          ),
        ),
      ],
    );
  }

  // --- Send

  Widget _bar(BuildContext context, {required bool small}) {
    final scheme = Theme.of(context).colorScheme;
    final picked = _picked;
    final making = _chosen.any((c) => c.jpeg == null);
    final one = picked.length != 1
        ? null
        : _post.tvs.where((t) => t.key == picked.first).firstOrNull?.name;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, small ? 8 : 16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        FilledButton(
          onPressed: _ready ? () => unawaited(_send()) : null,
          style: FilledButton.styleFrom(
            minimumSize: Size(double.infinity, small ? 46 : 54),
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            disabledBackgroundColor: familyButton,
            disabledForegroundColor: familyMuted,
            shape: const StadiumBorder(),
            textStyle: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          child: _sending || (making && _chosen.isNotEmpty)
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5)),
                  // Many photos take a while to be made ready.
                  if (making && _chosen.length > 1) ...[
                    const SizedBox(width: 12),
                    Text(tr('{i} of {n}', {
                      'i': _chosen.where((c) => c.jpeg != null).length,
                      'n': _chosen.length,
                    })),
                  ],
                ])
              : Text(
                  one != null
                      ? tr('Send to {tv}', {'tv': one})
                      : picked.isEmpty
                          ? tr('Send')
                          : trPlural(picked.length, 'Send to {n} TV',
                              'Send to {n} TVs'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
        ),
        if (!small) ...[
          const SizedBox(height: 12),
          Text(
            tr('Saved only on your phone and on their TV.'),
            textAlign: TextAlign.center,
            style:
                const TextStyle(fontSize: 13, height: 1.4, color: familyMuted),
          ),
        ],
      ]),
    );
  }

  // --- what was sent

  List<Widget> _sent(BuildContext context) {
    final posted = _post.posted;
    if (posted.isEmpty) return const [];
    // A photo once, with every TV it went to; the ones sent together are one.
    final photos = <String, List<FamilyPosted>>{};
    for (final p in posted) {
      (photos[p.batch ?? p.photoId] ??= []).add(p);
    }
    final again = posted.any((p) =>
        p.state == FamilyPostState.waiting ||
        p.state == FamilyPostState.full ||
        p.state == FamilyPostState.failed);
    return [
      Row(children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(tr('Sent'),
                style: const TextStyle(fontSize: 14, color: familyMuted)),
          ),
        ),
        if (again)
          TextButton(
            onPressed: () => unawaited(_post.retry()),
            child: Text(tr('Try again')),
          ),
      ]),
      for (final MapEntry(:key, value: p) in photos.entries)
        _SentPhoto(
          key: ValueKey('sent-$key'),
          photo: p,
          onForget: () => unawaited(_forget(p)),
        ),
    ];
  }
}

InputDecoration _field(BuildContext context, bool readOnly) {
  OutlineInputBorder line(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color, width: width));
  return InputDecoration(
    filled: true,
    fillColor: familyBox,
    counterText: '',
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    border: line(familyLine, 1.5),
    enabledBorder: line(familyLine, 1.5),
    disabledBorder: line(familyLine, 1.5),
    focusedBorder: line(Theme.of(context).colorScheme.primary, 2),
  );
}

class _TvCard extends StatelessWidget {
  const _TvCard(
      {required this.tv, required this.on, required this.onTap, this.onHold});
  final FamilyTv tv;
  final bool on;
  final VoidCallback onTap;
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final where = switch (tv.reach) {
      FamilyTvReach.wifi when !tv.known =>
        tr('On this Wi-Fi. It asks there the first time.'),
      FamilyTvReach.wifi => tr('On this Wi-Fi'),
      FamilyTvReach.away => tr('On now, somewhere else'),
      FamilyTvReach.off => tr('Off now. It gets there when the TV is on.'),
    };
    return Semantics(
      button: true,
      checked: on,
      child: Material(
        color: familyBox,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: on ? scheme.primary : familyLine, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onHold,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(children: [
                Icon(Icons.tv,
                    size: 24, color: on ? scheme.primary : familyMuted),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tv.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: familyText)),
                      const SizedBox(height: 2),
                      Text(where,
                          style: const TextStyle(
                              fontSize: 14, height: 1.35, color: familyMuted)),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on ? scheme.primary : null,
                    border: on
                        ? null
                        : Border.all(color: const Color(0xFF77716A), width: 2),
                  ),
                  child: on
                      ? Icon(Icons.check, size: 17, color: scheme.onPrimary)
                      : null,
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One photo that was sent, or the ones that were sent together: how they are
/// doing on each TV.
class _SentPhoto extends StatelessWidget {
  const _SentPhoto({super.key, required this.photo, required this.onForget});
  final List<FamilyPosted> photo;
  final VoidCallback onForget;

  /// "Today, 19:12": it stands at the start of a line.
  static String _when(DateTime t) {
    final day = familyDayTime(t);
    return '${day[0].toUpperCase()}${day.substring(1)}';
  }

  static (IconData, String) _state(FamilyPosted p) {
    final tv = {'tv': p.tvName};
    if (p.heart) {
      return (Icons.favorite, tr('{tv}: a heart came back', tv));
    }
    return switch (p.state) {
      FamilyPostState.waiting => (
          Icons.schedule,
          tr('{tv}: waits until the TV is on', tv)
        ),
      FamilyPostState.sending => (
          Icons.arrow_upward,
          tr('{tv}: on its way', tv)
        ),
      FamilyPostState.asking => (
          Icons.help_outline,
          tr('{tv}: asks on the TV first', tv)
        ),
      FamilyPostState.arrived => (Icons.check, tr('{tv}: arrived', tv)),
      FamilyPostState.refused => (
          Icons.block,
          tr('{tv}: doesn\'t take your photos', tv)
        ),
      FamilyPostState.failed => (
          Icons.error_outline,
          tr('{tv}: couldn\'t be saved there', tv)
        ),
      FamilyPostState.full => (
          Icons.error_outline,
          tr('{tv}: the album there is full', tv)
        ),
    };
  }

  /// Photos sent together, on one TV: hearts, what stands in the way of the
  /// ones that aren't there, and how many are.
  static (IconData, String) _together(List<FamilyPosted> on) {
    final tv = {'tv': on.first.tvName};
    final hearts = on.where((p) => p.heart).length;
    if (hearts == 1) return _state(on.firstWhere((p) => p.heart));
    if (hearts > 1) {
      return (
        Icons.favorite,
        tr('{tv}: {n} hearts came back', {...tv, 'n': hearts})
      );
    }
    final there = on.where((p) => p.state == FamilyPostState.arrived).length;
    if (there == on.length) return _state(on.first);
    for (final s in const [
      FamilyPostState.asking,
      FamilyPostState.sending,
      FamilyPostState.refused,
      FamilyPostState.full,
      FamilyPostState.waiting,
    ]) {
      final p = on.where((p) => p.state == s).firstOrNull;
      if (p != null) return _state(p);
    }
    return _state(on.firstWhere((p) => p.state == FamilyPostState.failed));
  }

  @override
  Widget build(BuildContext context) {
    final first = photo.first;
    final px = (56 * MediaQuery.devicePixelRatioOf(context)).round();
    final count = {for (final p in photo) p.photoId}.length;
    final tvs = <String, List<FamilyPosted>>{};
    for (final p in photo) {
      (tvs[p.tvKey] ??= []).add(p);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox.square(
          dimension: 56,
          child: ColoredBox(
            color: familyBox,
            child: Image.file(
              File(first.preview),
              fit: BoxFit.cover,
              cacheWidth: px * 2,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const Icon(
                  Icons.image_not_supported_outlined,
                  color: familyMuted),
            ),
          ),
        ),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              first.words.isEmpty ? _when(first.sentAt) : first.words,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600, color: familyText),
            ),
            if (count > 1)
              Text(trPlural(count, '{n} photo', '{n} photos'),
                  style: const TextStyle(
                      fontSize: 14, height: 1.35, color: familySoft)),
            for (final on in tvs.values) _onTv(context, on),
          ],
        ),
      ),
      IconButton(
        tooltip: tr('Remove'),
        onPressed: onForget,
        icon: const Icon(Icons.close, size: 20, color: familyMuted),
      ),
    ]);
  }

  /// One TV's line; many photos on their way have their bar under it.
  Widget _onTv(BuildContext context, List<FamilyPosted> on) {
    final (icon, text) = on.length == 1 ? _state(on.single) : _together(on);
    final heart = on.any((p) => p.heart);
    final there = on.where((p) => p.state == FamilyPostState.arrived).length;
    final under = on.length > 1 && there < on.length;
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(icon,
                    size: 15, color: heart ? vesperGold : familyMuted),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                    under
                        ? '$text · ${tr('{i} of {n}', {
                                'i': there,
                                'n': on.length
                              })}'
                        : text,
                    style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: heart ? familyText : familyMuted)),
              ),
            ],
          ),
          if (under)
            Padding(
              padding: const EdgeInsets.fromLTRB(21, 5, 0, 3),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                    value: there / on.length,
                    minHeight: 4,
                    color: Theme.of(context).colorScheme.primary,
                    backgroundColor: familyLine),
              ),
            ),
        ],
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});
  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  // All of it selected: typing replaces it.
  late final _text = TextEditingController.fromValue(TextEditingValue(
      text: widget.name,
      selection:
          TextSelection(baseOffset: 0, extentOffset: widget.name.length)));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('Your name on the photos')),
        content: FocusNodeOwner(
          builder: (context, node) => TvTextFieldGate(
            focusNode: node,
            builder: (context, readOnly) => TextField(
              controller: _text,
              focusNode: node,
              readOnly: readOnly,
              autofocus: true,
              maxLength: 40,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _done(),
              decoration: _field(context, readOnly),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Cancel'))),
          FilledButton(onPressed: _done, child: Text(tr('Save'))),
        ],
      );
}
