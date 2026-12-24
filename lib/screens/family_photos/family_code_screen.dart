// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_post.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_text_field_gate.dart';
import 'family_ui.dart';

/// "Send to someone else's TV": the six digits that TV shows, then the four
/// both screens show while its viewer is asked. Closes with true once that TV
/// said yes.
class FamilyCodeScreen extends StatefulWidget {
  const FamilyCodeScreen({super.key, required this.post});
  final FamilyPhotoPost post;

  @override
  State<FamilyCodeScreen> createState() => _FamilyCodeScreenState();
}

class _FamilyCodeScreenState extends State<FamilyCodeScreen> {
  final _code = TextEditingController();
  final _node = FocusNode(debugLabel: 'family-code');
  bool _asking = false;
  String? _tv, _check, _error;

  @override
  void dispose() {
    if (_asking) widget.post.cancelJoin();
    _code.dispose();
    _node.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final code = _code.text;
    if (_asking || code.length != 6) return;
    _node.unfocus();
    setState(() {
      _asking = true;
      _error = _tv = _check = null;
    });
    FamilyJoinResult result;
    try {
      result = await widget.post.join(code, onCheck: (tv, check) {
        if (!mounted) return;
        setState(() {
          _tv = tv;
          _check = check;
        });
      });
    } catch (e) {
      debugPrint('FamilyPhotos: the code failed (${e.runtimeType})');
      result = FamilyJoinResult.unavailable;
    }
    if (!mounted) return;
    if (result == FamilyJoinResult.joined) {
      _asking = false;
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _asking = false;
      _tv = _check = null;
      _error = switch (result) {
        FamilyJoinResult.wrongCode =>
          tr('That code is wrong or has run out. Ask for a new one.'),
        FamilyJoinResult.refused => tr('They said no on the TV.'),
        FamilyJoinResult.noAnswer => tr('Nobody answered on the TV.'),
        _ => tr(
            'VesperTV\'s server can\'t be reached. Check this phone\'s internet connection.'),
      };
      if (result == FamilyJoinResult.wrongCode) _code.clear();
    });
    _node.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    const text = TextStyle(fontSize: 16, height: 1.45, color: familySoft);
    final check = _check;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.8,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          const RepaintBoundary(child: SettingsBackdrop()),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                  children: [
                    Row(children: [
                      Transform.translate(
                        offset: const Offset(-8, 0),
                        child: IconButton(
                          tooltip: tr('Back'),
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.arrow_back, color: familyText),
                        ),
                      ),
                      Expanded(
                        child: Text(tr('Send to someone else\'s TV'),
                            style: const TextStyle(
                                fontSize: 23,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                                color: familyText)),
                      ),
                    ]),
                    const SizedBox(height: 18),
                    if (check == null) ...[
                      Text(
                        tr('On their TV: Family photos > Settings > Let someone send photos. Type the six digits it shows.'),
                        style: text,
                      ),
                      const SizedBox(height: 18),
                      TvTextFieldGate(
                        focusNode: _node,
                        builder: (context, readOnly) => TextField(
                          controller: _code,
                          focusNode: _node,
                          readOnly: readOnly,
                          enabled: !_asking,
                          autofocus: true,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          onChanged: (v) {
                            if (v.length == 6) unawaited(_join());
                          },
                          onSubmitted: (_) => unawaited(_join()),
                          style: const TextStyle(
                            fontSize: 34,
                            letterSpacing: 10,
                            fontWeight: FontWeight.w600,
                            color: familyText,
                          ),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: familyBox,
                            hintText: '••••••',
                            hintStyle: const TextStyle(color: familyLine),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: const BorderSide(color: familyLine),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(color: accent, width: 2),
                            ),
                          ),
                        ),
                      ),
                    ] else ...[
                      Text(
                        tr('{tv} shows four digits too. Are they the same?',
                            {'tv': _tv ?? ''}),
                        style: text,
                      ),
                      const SizedBox(height: 18),
                      Center(
                        child: Text(
                          check,
                          style: TextStyle(
                            fontSize: 56,
                            letterSpacing: 12,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('If they are, somebody there has to say yes on the TV. If not, go back.'),
                        style: text,
                      ),
                    ],
                    const SizedBox(height: 22),
                    if (_asking)
                      const Center(child: CircularProgressIndicator())
                    else if (_error != null)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.error_outline, size: 22, color: accent),
                          const SizedBox(width: 10),
                          Expanded(child: Text(_error!, style: text)),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
