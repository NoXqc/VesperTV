// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/remote_assist/assist_host.dart';
import '../../widgets/tv_dialog_option.dart';

/// "Let {name} manage this TV?" on the managed TV (services/manage/): the
/// sync's mother ship is asking for the first time. True = yes from now on,
/// false = no, null = no answer (Back, [timeout], VesperTV leaving the
/// screen, the mother ship gone). It comes over whatever plays, so an OK
/// already on its way never answers it.
Future<bool?> showManageAsk(BuildContext context, String name,
    {AssistHost? host, Duration timeout = const Duration(seconds: 90)}) {
  final answer = Completer<bool?>();
  void done(bool? value) {
    if (!answer.isCompleted) answer.complete(value);
  }

  unawaited(showDialog<bool>(
    context: context,
    builder: (_) => _ManageAsk(
        name: name,
        host: host ?? AssistHost.instance,
        timeout: timeout,
        onGone: () => done(null)),
  ).then(done));
  return answer.future;
}

class _ManageAsk extends StatefulWidget {
  const _ManageAsk(
      {required this.name,
      required this.host,
      required this.timeout,
      required this.onGone});

  final String name;
  final AssistHost host;
  final Duration timeout;

  /// Taken away without an answer.
  final VoidCallback onGone;

  @override
  State<_ManageAsk> createState() => _ManageAskState();
}

class _ManageAskState extends State<_ManageAsk> with WidgetsBindingObserver {
  static final _okKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  Timer? _timer, _arm;
  ModalRoute<Object?>? _route;

  /// Deaf for 1.2 s, and until an OK held since before is let go
  /// (RemoteAssistScreen's rule).
  bool _deaf = true;
  bool _waitRelease = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    _waitRelease =
        HardwareKeyboard.instance.logicalKeysPressed.any(_okKeys.contains);
    _arm = Timer(const Duration(milliseconds: 1200), () => _deaf = false);
    _timer = Timer(widget.timeout, _close);
    widget.host.addListener(_hostChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyUpEvent && _okKeys.contains(e.logicalKey)) _waitRelease = false;
    return false;
  }

  /// The mother ship left, or the connection went: nothing to answer.
  void _hostChanged() {
    if (widget.host.state != AssistHostState.asking) _close();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _close();
    }
  }

  void _pick(bool yes) {
    if (_deaf || _waitRelease) return;
    widget.host.removeListener(_hostChanged);
    Navigator.of(context).pop(yes);
  }

  void _close() {
    widget.host.removeListener(_hostChanged);
    widget.onGone();
    final route = _route;
    if (mounted && route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _arm?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    widget.host.removeListener(_hostChanged);
    widget.onGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return AlertDialog(
      backgroundColor: Colors.black.withValues(alpha: 0.92),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withValues(alpha: 0.6)),
      ),
      title: Row(children: [
        Icon(Icons.support_agent, color: accent),
        const SizedBox(width: 10),
        Flexible(
            child:
                Text(tr('Let {name} manage this TV?', {'name': widget.name}))),
      ]),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Text([
            tr('{name} is the mother ship of your sync. They will see VesperTV on this TV and press its buttons, now and whenever you need help.',
                {'name': widget.name}),
            tr('A gold bar always shows while they are connected. Holding Back for 3 seconds stops them.'),
          ].join('\n\n')),
        ),
      ),
      actions: [
        TvDialogOption(
          onPressed: () => _pick(false),
          child: Text(tr('No')),
        ),
        TvDialogOption(
          autofocus: true,
          onPressed: () => _pick(true),
          child: Text(tr('Yes')),
        ),
      ],
    );
  }
}
