import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../models/cyberpunk_palette.dart' show vesperGold;
import '../../services/app_preferences.dart';
import '../../services/supporters_lounge.dart';
import '../../utils/desktop_platform.dart';
import '../../utils/reveal_on_screen.dart';
import '../../utils/time_format.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/release_notes_view.dart' show ScrollingNotes;
import '../../widgets/settings_scaffold.dart';
import '../../widgets/supporter_tag.dart';
import '../../widgets/tv_dialog_option.dart';
import '../../widgets/tv_text_field_gate.dart';
import 'support_screen.dart';

/// Settings > Supporters' lounge (owner, 2026-12-30;
/// dev-notes/supporters-lounge.md). Locked: what it is, greyed out, with
/// "you're not missing any features", and the code field. Open: the chat
/// with the developer. The page follows [SupportersLounge], so a code turned
/// off while it is open locks it again.
class SupportersLoungeScreen extends StatelessWidget {
  const SupportersLoungeScreen({super.key});

  @override
  Widget build(BuildContext context) => SettingsScaffold(
        title: tr("Supporters' lounge"),
        // Two panels of its own.
        panel: false,
        body: ListenableBuilder(
          listenable: SupportersLounge.instance,
          builder: (context, _) => SupportersLounge.instance.unlocked
              ? const _Chat()
              : const _Locked(),
        ),
      );
}

// ------------------------------------------------------------------- layout

/// The wall on the left half, the chat (or what stands in front of it) on
/// the right one (owner, 2026-12-30: "the Chat box on the half right. The
/// wall on the left so it's in plain sight"). [upright]: a phone held
/// upright, too narrow for two halves.
class _Halves extends StatelessWidget {
  const _Halves(
      {required this.left, required this.right, required this.upright});

  final Widget left;
  final Widget right;
  final Widget upright;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, limits) => limits.maxWidth < 640
              ? upright
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1500),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: GlassPanel(child: left)),
                          const SizedBox(width: 12),
                          Expanded(child: GlassPanel(child: right)),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      );
}

/// A half's title.
class _Title extends StatelessWidget {
  const _Title(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 20, color: vesperGold),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text,
              style: const TextStyle(
                  color: vesperGold,
                  fontSize: 15,
                  fontWeight: FontWeight.w700)),
        ),
      ]);
}

// ------------------------------------------------------------------- locked

class _Locked extends StatefulWidget {
  const _Locked();

  @override
  State<_Locked> createState() => _LockedState();
}

class _LockedState extends State<_Locked> {
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  final _unlockFocus = FocusNode();
  bool _busy = false;
  // Turned off while the lounge was open: said here.
  LoungeProblem? _problem = SupportersLounge.instance.problem;

  @override
  void dispose() {
    _code.dispose();
    _codeFocus.dispose();
    _unlockFocus.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_busy) return;
    if (_code.text.trim().isEmpty) {
      _codeFocus.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    final problem = await SupportersLounge.instance.unlock(_code.text);
    // Open: this page is the chat now.
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: Colors.white60);
    final door = [
      Text(
        tr("You're not missing any features: every one of them is free for everyone."),
        style: const TextStyle(color: vesperGold, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 14),
      TvTextFieldGate(
        focusNode: _codeFocus,
        onTypingEnded: () => _unlockFocus.requestFocus(),
        builder: (context, readOnly) => TextField(
          key: const ValueKey('lounge-code'),
          controller: _code,
          focusNode: _codeFocus,
          readOnly: readOnly,
          autofocus: context.read<AppPreferences>().isTelevision,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          style: const TextStyle(letterSpacing: 1.5),
          onSubmitted: (_) => _unlock(),
          decoration: InputDecoration(
            labelText: tr('Your supporter code'),
            hintText: 'VESPER-XXXX-XXXX',
            // An example, not a code that is already there.
            hintStyle: const TextStyle(color: Colors.white30),
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 12, runSpacing: 12, children: [
        OutlinedButton.icon(
          focusNode: _unlockFocus,
          onPressed: _unlock,
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.lock_open),
          label: Text(tr('Unlock')),
        ),
        OutlinedButton.icon(
          onPressed: () => openSettingsPage<void>(
              context, (_) => const SupportScreen(lounge: false),
              floating: true),
          icon: const Icon(Icons.favorite_outline),
          label: Text(tr('How to support')),
        ),
      ]),
      if (_problem case final problem?) ...[
        const SizedBox(height: 12),
        Text(problem.text,
            key: const ValueKey('lounge-problem'),
            style: TextStyle(color: theme.colorScheme.error)),
      ],
      const SizedBox(height: 14),
      Text(
          tr('No code yet? After supporting, write to NoX on Discord to get yours.'),
          style: muted),
      const SizedBox(height: 4),
      Text(tr('Got an idea? Anyone can send one on Discord with /suggest.'),
          style: muted),
    ];
    return _Halves(
      left: const _WallPanel(),
      right: RevealListEnd(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LoungePerks(),
              const SizedBox(height: 14),
              ...door,
            ],
          ),
        ),
      ),
      upright: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(
                'A thank-you for the people who help keep VesperTV running.')),
            const SizedBox(height: 8),
            ...door,
            const SizedBox(height: 24),
            const LoungePerks(),
            const SizedBox(height: 24),
            _Title(Icons.groups_outlined, tr('Founders wall')),
            const SizedBox(height: 10),
            const _Wall(),
          ],
        ),
      ),
    );
  }
}

/// What is behind the lock, greyed out (also in Settings, beside its entry).
class LoungePerks extends StatelessWidget {
  const LoungePerks({super.key, this.dense = false});

  /// Half of a TV's Settings page: all of it in view.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    Widget row(IconData icon, String text) => Padding(
          padding: EdgeInsets.symmetric(vertical: dense ? 2 : 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: dense ? 16 : 20),
            SizedBox(width: dense ? 9 : 12),
            Expanded(
                child: Text(text,
                    style: dense
                        ? const TextStyle(fontSize: 13, height: 1.25)
                        : null)),
          ]),
        );
    return Opacity(
      opacity: 0.5,
      child: Container(
        padding: dense
            ? const EdgeInsets.fromLTRB(14, 12, 12, 9)
            : const EdgeInsets.fromLTRB(18, 14, 18, 12),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white30),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.lock, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tr('For founders and supporters'),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 6),
            row(Icons.forum_outlined,
                tr('Write to NoX directly and read the answers here')),
            row(Icons.workspace_premium_outlined,
                tr('A Founder or Supporter tag beside the VesperTV name')),
            row(Icons.auto_awesome_outlined,
                tr('A thank-you when VesperTV starts')),
            row(Icons.nights_stay_outlined,
                tr('Cosmos, a theme of its own: gold dust, a nebula, northern lights or a black hole')),
            row(Icons.groups_outlined, tr('Your name on the founders wall')),
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------- wall

/// The names, loaded once and again when this viewer joins or leaves them.
/// [dense]: a line for each kind, its names after its badge (the top of a
/// phone). [front]: so on Settings' first page, larger, and smaller again as
/// the names get many (owner, 2026-12-30: "scrollable if it gets long or make
/// the Fonts smaller": both); [thanks] keeps the line above.
class _Wall extends StatefulWidget {
  const _Wall({bool dense = false, this.front = false, this.thanks = false})
      : dense = dense || front;

  final bool dense;
  final bool front;
  final bool thanks;

  double sizeFor(LoungeWall wall) {
    if (!front) return 14;
    final names =
        wall.moderators.length + wall.founders.length + wall.supporters.length;
    return names <= 14
        ? 17
        : names <= 30
            ? 15.5
            : 14;
  }

  @override
  State<_Wall> createState() => _WallState();
}

class _WallState extends State<_Wall> {
  LoungeWall? _wall = SupportersLounge.lastWall;
  late bool _loading = _wall == null;
  bool _on = SupportersLounge.instance.onWall;

  @override
  void initState() {
    super.initState();
    SupportersLounge.instance.addListener(_changed);
    if (!SupportersLounge.wallFresh) unawaited(_load());
  }

  @override
  void dispose() {
    SupportersLounge.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (_on == SupportersLounge.instance.onWall) return;
    _on = SupportersLounge.instance.onWall;
    unawaited(_load());
  }

  Future<void> _load() async {
    final wall = await SupportersLounge.wall();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _wall = wall ?? _wall;
    });
  }

  @override
  Widget build(BuildContext context) {
    final wall = _wall;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(heightFactor: 1, child: CircularProgressIndicator()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.dense || widget.thanks || wall == null || wall.isEmpty)
          Text(
            wall == null
                ? LoungeProblem.offline.text
                : wall.isEmpty
                    ? tr('No names yet.')
                    : tr(
                        'These people help keep VesperTV free for everyone. Thank you!'),
            style: const TextStyle(color: Colors.white70),
          ),
        if (wall != null) ...[
          for (final (kind, names) in [
            (SupporterKind.moderator, wall.moderators),
            (SupporterKind.founder, wall.founders),
            (SupporterKind.supporter, wall.supporters),
          ])
            _names(kind, names, widget.sizeFor(wall)),
        ],
      ],
    );
  }

  Widget _names(SupporterKind kind, List<String> names, double size) {
    if (names.isEmpty) return const SizedBox.shrink();
    final plain = kind == SupporterKind.supporter;
    final badge = SupporterBadge(kind: kind, fontSize: widget.dense ? 11 : 13);
    final list = [
      for (final name in names)
        Text(name,
            style: TextStyle(
                fontSize: widget.dense
                    ? size
                    : plain
                        ? 16
                        : 19,
                fontWeight: plain ? FontWeight.w400 : FontWeight.w600)),
    ];
    return Padding(
      padding: EdgeInsets.only(top: widget.dense ? size - 8 : 18),
      child: widget.dense
          ? Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [badge, ...list])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              badge,
              const SizedBox(height: 8),
              Wrap(spacing: 22, runSpacing: 6, children: list),
            ]),
    );
  }
}

/// The lounge's left half: who you are ([header], unlocked), the wall, and
/// what goes under it. A wall longer than its place is a stop for the
/// remote, which scrolls it.
class _WallPanel extends StatelessWidget {
  const _WallPanel({this.header, this.footer});

  final Widget? header;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (header case final header?) ...[
              header,
              const Divider(height: 25, color: Colors.white12),
            ],
            _Title(Icons.groups_outlined, tr('Founders wall')),
            const SizedBox(height: 6),
            const Expanded(child: ScrollingNotes(child: _Wall())),
            if (footer case final footer?) ...[
              const SizedBox(height: 10),
              footer,
            ],
          ],
        ),
      );
}

/// Under the rows of Settings > Supporters' lounge: the wall itself (owner,
/// 2026-12-30: "I would have the founders wall actually show up there so its
/// visible right away"). Without a code, what supporters get stands beside
/// it. On a TV or computer a wall longer than the room left is a stop for
/// the remote, which scrolls it; a phone's page scrolls as a whole.
class LoungeFront extends StatelessWidget {
  const LoungeFront({super.key, required this.locked, required this.touch});

  final bool locked;
  final bool touch;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
        child: LayoutBuilder(builder: (context, box) {
          final beside = locked && box.maxWidth >= 520;
          final room =
              (MediaQuery.sizeOf(context).height - 312).clamp(170.0, 620.0);
          final names = _Wall(front: true, thanks: !beside);
          final wall = Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 14, 10),
            decoration: BoxDecoration(
              color: vesperGold.withValues(alpha: 0.05),
              border: Border.all(color: vesperGold.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Title(Icons.groups_outlined, tr('Founders wall')),
                const SizedBox(height: 8),
                if (touch)
                  names
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: room - 60),
                    child: ScrollingNotes(child: names),
                  ),
              ],
            ),
          );
          if (!locked) return wall;
          if (!beside) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [wall, const SizedBox(height: 12), const LoungePerks()],
            );
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: wall),
            const SizedBox(width: 12),
            const Expanded(child: LoungePerks(dense: true)),
          ]);
        }),
      );
}

// --------------------------------------------------------------------- chat

class _Chat extends StatefulWidget {
  const _Chat();

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  final _text = TextEditingController();
  final _textFocus = FocusNode();
  final _sendFocus = FocusNode();
  final _scroll = ScrollController();
  Timer? _poll;
  bool _sending = false;
  LoungeProblem? _problem;

  SupportersLounge get _lounge => SupportersLounge.instance;

  @override
  void initState() {
    super.initState();
    // Its own listener: the page above keeps one const chat, which its
    // rebuilds never reach.
    _lounge.addListener(_changed);
    _lounge.reading = true;
    unawaited(_look());
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (ModalRoute.of(context)?.isCurrent ?? true) unawaited(_look());
    });
    // The remote starts on the message field (after Unlock too, whose
    // button is gone with the locked page).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.read<AppPreferences>().isTelevision) {
        _textFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _lounge.removeListener(_changed);
    _lounge.reading = false;
    _text.dispose();
    _textFocus.dispose();
    _sendFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _look() async {
    final problem = await _lounge.look();
    if (mounted && problem != _problem) setState(() => _problem = problem);
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (_sending) return;
    if (text.isEmpty) {
      _textFocus.requestFocus();
      return;
    }
    setState(() => _sending = true);
    final problem = await _lounge.say(text);
    if (!mounted) return;
    if (problem == null) {
      _text.clear();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    setState(() {
      _sending = false;
      _problem = problem;
    });
  }

  /// Up / Down on the message field scroll the talk (the messages aren't
  /// stops of their own); at the top Up goes on to Back, at the newest
  /// message Down goes on to the buttons.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || TvTextFieldGate.isEditing(_textFocus)) {
      return KeyEventResult.ignored;
    }
    // A computer's or a phone's keyboard moves the cursor in the field.
    if (_textFocus.hasFocus && !context.read<AppPreferences>().isTelevision) {
      return KeyEventResult.ignored;
    }
    final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
    final down = event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!up && !down) return KeyEventResult.ignored;
    // Reversed list: 0 is the newest message.
    final at = _scroll.hasClients ? _scroll.position : null;
    if (down && (at == null || at.pixels <= 0.5)) {
      // Send, not the button nearest to the field's middle.
      _sendFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (at == null) return KeyEventResult.ignored;
    if (up && at.pixels >= at.maxScrollExtent - 0.5) {
      return event is KeyRepeatEvent
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    final step = math.max(60.0, at.viewportDimension * 0.5);
    _scroll.jumpTo(
        (at.pixels + (up ? step : -step)).clamp(0.0, at.maxScrollExtent));
    return KeyEventResult.handled;
  }

  Future<void> _fromPhone() => openSettingsPage<void>(
      context, (_) => _PhonePage(code: _lounge.code ?? ''),
      floating: true);

  Future<void> _options() async {
    await showGlassMenu<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: _lounge,
        builder: (context, _) {
          Widget toggle(String text, bool on, VoidCallback flip,
                  {bool autofocus = false}) =>
              TvDialogOption(
                autofocus: autofocus,
                onPressed: flip,
                child: Row(children: [
                  Expanded(child: Text(text)),
                  Icon(on ? Icons.check_box : Icons.check_box_outline_blank,
                      size: 20),
                ]),
              );
          return GlassMenuDialog(
            maxWidth: 420,
            title: Text(tr('Options')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                toggle(tr('Show my name on the founders wall'), _lounge.onWall,
                    () async {
                  final problem = await _lounge.setOnWall(!_lounge.onWall);
                  if (mounted && problem != null) {
                    setState(() => _problem = problem);
                  }
                }, autofocus: true),
                toggle(
                    tr('Show my tag beside the VesperTV name'),
                    _lounge.showTag,
                    () => _lounge.setShowTag(!_lounge.showTag)),
                TvDialogOption(
                  onPressed: () {
                    Navigator.of(context).pop();
                    unawaited(_lounge.lock());
                  },
                  child: Text(tr('Remove my code from VesperTV')),
                ),
                TvDialogOption(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(tr('Close')),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tv = context.read<AppPreferences>().isTelevision;
    final messages = _lounge.messages.reversed.toList();
    final field = TvTextFieldGate(
      focusNode: _textFocus,
      onTypingEnded: () => _sendFocus.requestFocus(),
      builder: (context, readOnly) => TextField(
        key: const ValueKey('lounge-text'),
        controller: _text,
        focusNode: _textFocus,
        readOnly: readOnly,
        minLines: 1,
        maxLines: 4,
        maxLength: SupportersLounge.maxText,
        buildCounter: (_,
                {required currentLength, required isFocused, maxLength}) =>
            currentLength > SupportersLounge.maxText - 200
                ? Text('$currentLength / $maxLength')
                : null,
        textInputAction: tv ? TextInputAction.done : TextInputAction.newline,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (_) => _sendFocus.requestFocus(),
        decoration: InputDecoration(
          hintText: tr('An idea, a wish, a question…'),
          border: const OutlineInputBorder(),
        ),
      ),
    );
    final send = OutlinedButton.icon(
      key: const ValueKey('lounge-send'),
      focusNode: _sendFocus,
      onPressed: _send,
      icon: _sending
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.send),
      label: Text(tr('Send')),
    );
    // Only listens: never a stop of its own (CLAUDE.md §10).
    Widget scrollsTalk(Widget child) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: child);
    final chat = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Text(
                    tr('Nothing here yet. What would make VesperTV better for you?'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white60),
                  ),
                )
              : Scrollbar(
                  controller: _scroll,
                  child: ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.only(right: 10),
                    itemCount: messages.length,
                    itemBuilder: (context, i) => _Bubble(messages[i]),
                  ),
                ),
        ),
        if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(problem.text,
                key: const ValueKey('lounge-problem'),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const SizedBox(height: 10),
        if (tv || isDesktopTarget) ...[
          scrollsTalk(field),
          const SizedBox(height: 10),
          Row(children: [
            send,
            const SizedBox(width: 10),
            Flexible(
              child: OutlinedButton.icon(
                onPressed: _fromPhone,
                icon: const Icon(Icons.qr_code_2),
                label: Text(tr('From phone'),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ]),
        ] else
          Row(children: [
            Expanded(child: scrollsTalk(field)),
            const SizedBox(width: 10),
            send,
          ]),
      ],
    );
    return _Halves(
      left: _WallPanel(
        header: _header(context),
        footer: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _options,
            icon: const Icon(Icons.tune),
            label: Text(tr('Options')),
          ),
        ),
      ),
      right: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Title(Icons.forum_outlined,
                tr('Write to NoX directly and read the answers here')),
            const SizedBox(height: 8),
            Expanded(child: chat),
          ],
        ),
      ),
      upright: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: _header(context)),
              IconButton(
                  tooltip: tr('Options'),
                  onPressed: _options,
                  icon: const Icon(Icons.tune)),
            ]),
            // The keyboard needs the room.
            if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 170),
                child: GlassPanel(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Title(Icons.groups_outlined, tr('Founders wall')),
                        const SizedBox(height: 4),
                        const _Wall(dense: true),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Expanded(child: chat),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final since = _lounge.since;
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(_lounge.name, style: Theme.of(context).textTheme.titleLarge),
        SupporterBadge(
            kind: _lounge.kind ?? SupporterKind.supporter, fontSize: 13),
        if (since != null)
          Text(
            tr('Since {month}. Thank you!',
                {'month': DateFormat.yMMMM().format(since)}),
            style: const TextStyle(color: Colors.white60),
          ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.message);

  final LoungeMessage message;

  @override
  Widget build(BuildContext context) {
    final mine = message.mine;
    final at = message.at;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: 0.8,
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 5),
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
            decoration: BoxDecoration(
              color: mine
                  ? vesperGold.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!mine)
                  const Text('NoX',
                      style: TextStyle(
                          color: vesperGold,
                          fontSize: 13,
                          fontWeight: FontWeight.w700)),
                Text(message.text),
                const SizedBox(height: 3),
                Text(
                  '${DateFormat.MMMd().format(at)} · ${TimeFormat.hm.format(at)}',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The lounge on the viewer's phone: the code is after the #, which a
/// browser never sends.
class _PhonePage extends StatelessWidget {
  const _PhonePage({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
        title: tr("Supporters' lounge"),
        body: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            Wrap(
              spacing: 24,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: QrImageView(
                      data: '${SupportersLounge.pageUrl}#$code', size: 190),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(tr(
                      'Scan it with your phone to write and read the answers there. It signs that phone in with your code.')),
                ),
              ],
            ),
          ],
        ),
      );
}
