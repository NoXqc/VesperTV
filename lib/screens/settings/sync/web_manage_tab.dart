// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../services/parental_pin.dart';
import '../../../services/web_manage/web_manage_crypto.dart';
import '../../../services/web_manage/web_manage_host.dart';
import '../../../services/web_manage/web_manage_relay.dart';
import '../../../utils/time_format.dart';
import '../../../widgets/pin_pad.dart';
import '../../../widgets/section_label.dart';
import '../../../widgets/setting_row.dart';
import '../../../widgets/settings_panel.dart';
import '../../../widgets/settings_scaffold.dart';
import '../../../widgets/tv_app_bar_button.dart';
import '../../../widgets/tv_menu_tile.dart';
import '../../../widgets/tv_switch_list_tile.dart';
import '../../../widgets/tv_text_field_gate.dart';
import '../sync_screen.dart' show SyncNavigation, confirmSync, syncAge;

/// Settings > Sync > **On the web** (owner, 2026-12-28), on the mother ship
/// only: the password, a code for a new browser and the browsers let in.
/// The page itself is tools/pair_relay/manage.html. dev-notes/web-manage.md.
class WebManageTab extends StatefulWidget {
  const WebManageTab(
      {super.key, required this.wide, required this.help, this.web});

  /// Room for two columns.
  final bool wide;

  /// Settings' help line.
  final ValueNotifier<String?> help;

  /// The app's own unless a test hands one in.
  final WebManage? web;

  @override
  State<WebManageTab> createState() => _WebManageTabState();
}

class _WebManageTabState extends State<WebManageTab> {
  late final _web = widget.web ?? WebManage.instance;
  final _nodes = <String, FocusNode>{};
  bool _busy = false;

  /// The code's or the closed door's end: nothing else says it is over.
  Timer? _end;

  static const _title =
      TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.25);
  static const _dim =
      TextStyle(fontSize: 12.5, color: Colors.white70, height: 1.3);

  @override
  void initState() {
    super.initState();
    _web.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    _web.removeListener(_changed);
    _end?.cancel();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _changed() {
    _end?.cancel();
    final ends = [
      if (_web.codeUntil case final t?) t,
      if (_web.closedUntil case final t?) t,
    ]..sort();
    if (ends.isNotEmpty) {
      final left = ends.first.difference(_web.clock());
      _end = Timer(left + const Duration(seconds: 1), _changed);
    }
    if (mounted) setState(() {});
  }

  FocusNode _node(String id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'On the web: $id'));

  /// The control pressed is gone (a password made, a browser removed): the
  /// remote goes to [id].
  void _focus(String id) => WidgetsBinding.instance.addPostFrameCallback((_) {
        final node = _nodes[id];
        if (mounted &&
            (node?.context?.mounted ?? false) &&
            (ModalRoute.of(context)?.isCurrent ?? false)) {
          node!.requestFocus();
        }
      });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The parental PIN, when there is one: who logs in can change every
  /// device.
  Future<bool> _unlock() async {
    if (!context.read<ParentalPin>().isSet) return true;
    if (!await promptForPin(context)) return false;
    await _web.pinGiven();
    return true;
  }

  Future<void> _pin() => _run(() async {
        if (await _unlock()) _focus('code');
      });

  Future<void> _password() => _run(() async {
        final first = !_web.hasPassword;
        if (!await _unlock() || !mounted) return;
        final made = await Navigator.of(context).push<bool>(MaterialPageRoute(
            builder: (_) => WebPasswordScreen(web: _web, first: first)));
        if (made != true || !mounted) return;
        if (first) await _web.newCode();
        _focus(first ? 'code' : 'password');
      });

  Future<void> _newCode() => _run(() async {
        if (!await _unlock() || !mounted) return;
        await _web.newCode();
      });

  Future<void> _turnOff() => _run(() async {
        final ok = await confirmSync(context, tr('Turn off'),
            tr('No browser can manage your devices after this. The password and the browsers you let in are forgotten.'));
        if (!ok || !mounted) return;
        await _web.turnOff();
        _focus('password');
      });

  Future<void> _remove(WebBrowser b, String title) => _run(() async {
        final ok = await confirmSync(
            context, title, tr('It needs a new code to come back in.'));
        if (!ok || !mounted) return;
        await _web.removeBrowser(b.id);
        _focus(_web.pinOwed ? 'pin' : 'code');
      });

  Widget _tile(String id, IconData icon, String title, VoidCallback tap,
          {String? help}) =>
      SettingRow(
        key: ValueKey('web-$id'),
        focusNode: _node(id),
        icon: icon,
        title: title,
        onFocusChange: (f) {
          if (f) widget.help.value = help;
        },
        onTap: () {
          if (!_busy) tap();
        },
      );

  Widget _card(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SettingsPanel(padding: const EdgeInsets.all(8), children: [
          Material(
              type: MaterialType.transparency,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children)),
        ]),
      );

  Widget _label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4), child: SectionLabel(text));

  /// A numbered step of the login, as the page asks for it.
  Widget _step(int n, String label, List<Widget> under) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              shape: BoxShape.circle, border: Border.all(color: accent)),
          child: Text('$n',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                  fontSize: 11.5,
                  height: 1,
                  color: accent,
                  fontWeight: FontWeight.w600)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: _dim),
            ...under,
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final about = tr(
        'Change playlists, channels, profiles and devices from any browser. This device saves every change.');
    if (!_web.hasPassword) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _label(tr('Manage on the web')),
        _card([
          Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(about, style: _dim)),
          _tile('password', Icons.key_outlined, tr('Create a password'),
              () => unawaited(_password()),
              help: tr(
                  'It stays on this device and never goes to our server. Forgot it? Make a new one here.')),
        ]),
      ]);
    }
    final code = _web.code, until = _web.codeUntil, closed = _web.closedUntil;
    final left = [
      _label(tr('Manage on the web')),
      if (_web.pinOwed)
        _card([
          _notice(
              tr('A parental PIN was set since. Enter it to open the web page again.'),
              scheme.primary),
          _tile('pin', Icons.lock_open_outlined, tr('Enter PIN'),
              () => unawaited(_pin())),
        ])
      else
        _card([
          _step(1, tr('On a computer or phone, open'), [
            Text(WebRelay.address,
                style: _title.copyWith(fontSize: 17, color: scheme.primary)),
          ]),
          _step(2, tr('Type this code'), [
            if (code != null && until != null) ...[
              Text('${code.substring(0, 4)} ${code.substring(4)}',
                  key: const ValueKey('web-code-shown'),
                  style: const TextStyle(
                      fontSize: 32,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                      fontFeatures: [FontFeature.tabularFigures()])),
              Text(
                  tr('Works once, until {time}.',
                      {'time': TimeFormat.hm.format(until)}),
                  style: _dim),
            ] else
              Text(tr('Press New code to let a browser in.'), style: _title),
          ]),
          _step(3, tr('Type your password'), const []),
          if (_web.trouble)
            _notice(
                tr('VesperTV\'s server doesn\'t answer. Check this device\'s internet connection.'),
                scheme.error),
          if (closed != null)
            _notice(
                tr('Too many wrong passwords: no login until {time}.',
                    {'time': TimeFormat.hm.format(closed)}),
                scheme.error),
          if (_busy) const LinearProgressIndicator(),
          _tile('code', Icons.pin_outlined, tr('New code'),
              () => unawaited(_newCode()),
              help:
                  '${tr('For a browser you haven\'t used before. It works once.')} ${tr('Next time, the password is enough.')}'),
          _tile('password', Icons.key_outlined, tr('Change password'),
              () => unawaited(_password()),
              help: tr('A page that is logged in has to log in again.')),
        ]),
    ];
    final browsers = [..._web.browsers]
      ..sort((a, b) => b.last.compareTo(a.last));
    final right = [
      _label(tr('Browsers you let in')),
      _card([
        if (_web.inUse && !_web.pinOwed)
          _notice(tr('A page is logged in now.'), scheme.primary),
        if (browsers.isEmpty)
          Padding(
              padding: const EdgeInsets.all(4),
              child: Text(tr('None yet.'), style: _dim)),
        for (final b in browsers) _browser(b),
        _tile('off', Icons.power_settings_new, tr('Turn off'),
            () => unawaited(_turnOff()),
            help: tr(
                'No browser can manage your devices after this. The password and the browsers you let in are forgotten.')),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
            tr('Keep VesperTV open here. The screen doesn\'t change while someone manages from the web, so you can go on watching.'),
            style: _dim),
      ),
    ];
    if (!widget.wide) {
      return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [...left, ...right]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, column) in [left, right].indexed) ...[
        if (i > 0) const SizedBox(width: 12),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: column)),
      ],
    ]);
  }

  Widget _notice(String text, Color color) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(text,
          style: _dim.copyWith(color: color, fontWeight: FontWeight.w600)));

  Widget _browser(WebBrowser b) {
    final name = b.name.isEmpty ? tr('Browser') : b.name;
    final remove = tr('Remove {name}', {'name': name});
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: _title),
            Text(tr('Used {when}', {'when': syncAge(b.last)}),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: _dim),
          ]),
        ),
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (f) {
            if (f) {
              widget.help.value = tr('It needs a new code to come back in.');
            }
          },
          child: Semantics(
            label: remove,
            button: true,
            child: TvAppBarButton.icon(
              key: ValueKey('web-remove-${b.id}'),
              icon: Icons.delete_outline,
              tooltip: remove,
              focusNode: _node('remove-${b.id}'),
              onTap: () {
                if (!_busy) unawaited(_remove(b, remove));
              },
            ),
          ),
        ),
      ]),
    );
  }
}

/// The password for the web page, typed twice. Pops true once it is saved.
class WebPasswordScreen extends StatefulWidget {
  const WebPasswordScreen({super.key, required this.web, required this.first});

  final WebManage web;

  /// None yet: a code comes next.
  final bool first;

  @override
  State<WebPasswordScreen> createState() => _WebPasswordScreenState();
}

class _WebPasswordScreenState extends State<WebPasswordScreen> {
  final _one = TextEditingController(), _two = TextEditingController();
  final _back = FocusNode(),
      _oneFocus = FocusNode(),
      _twoFocus = FocusNode(),
      _showFocus = FocusNode(),
      _saveFocus = FocusNode();
  bool _shown = false, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Else the remote starts on nothing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _oneFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _one.dispose();
    _two.dispose();
    for (final n in [_back, _oneFocus, _twoFocus, _showFocus, _saveFocus]) {
      n.dispose();
    }
    super.dispose();
  }

  String get _tooShort =>
      tr('At least {n} characters.', {'n': WebPassword.minLength});

  Future<void> _save() async {
    if (_busy) return;
    final wrong = _one.text.characters.length < WebPassword.minLength
        ? (_tooShort, _oneFocus)
        : _one.text != _two.text
            ? (tr('The two passwords aren\'t the same.'), _twoFocus)
            : null;
    if (wrong != null) {
      setState(() => _error = wrong.$1);
      wrong.$2.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    await widget.web.setPassword(_one.text);
    if (mounted) Navigator.of(context).pop(true);
  }

  Widget _field(TextEditingController text, FocusNode node, FocusNode next,
          String label) =>
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TvTextFieldGate(
          focusNode: node,
          builder: (context, readOnly) => TextField(
            controller: text,
            focusNode: node,
            readOnly: readOnly || _busy,
            obscureText: !_shown,
            autocorrect: false,
            enableSuggestions: false,
            // Never the phone's saved passwords: this one is VesperTV's own.
            autofillHints: null,
            keyboardType:
                _shown ? TextInputType.visiblePassword : TextInputType.text,
            textInputAction: identical(next, _saveFocus)
                ? TextInputAction.done
                : TextInputAction.next,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => next.requestFocus(),
            decoration: InputDecoration(
                labelText: label, border: const OutlineInputBorder()),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final title =
        widget.first ? tr('Create a password') : tr('Change password');
    return SyncNavigation(
      nodes: [_back, _oneFocus, _twoFocus, _showFocus, _saveFocus],
      child: SettingsScaffold(
        title: title,
        backFocusNode: _back,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                '${tr('You type it on the web page to manage your devices.')} $_tooShort'),
            _field(_one, _oneFocus, _twoFocus, tr('Password')),
            _field(_two, _twoFocus, _saveFocus, tr('Password again')),
            const SizedBox(height: 8),
            TvSwitchListTile(
              focusNode: _showFocus,
              title: Text(tr('Show the password')),
              value: _shown,
              onChanged: (on) => setState(() => _shown = on),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            if (_busy) const LinearProgressIndicator(),
            TvMenuTile(
                key: const ValueKey('web-password-save'),
                focusNode: _saveFocus,
                icon: Icons.check,
                title: widget.first ? tr('Save and show the code') : tr('Save'),
                onTap: () => unawaited(_save())),
            const SizedBox(height: 8),
            Text(
                tr('It stays on this device and never goes to our server. Forgot it? Make a new one here.'),
                style: const TextStyle(color: Colors.white70)),
          ]),
        ),
      ),
    );
  }
}
