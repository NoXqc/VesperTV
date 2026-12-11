// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../../widgets/mode_button.dart';
import 'walkthrough_coach.dart';
import 'walkthrough_step.dart';

/// Where the walkthrough is, for the small line at the top of every page
/// ("Playlist · 2 of 8"). Put in by the host ([WalkthroughScreen]); a card
/// without it (a step's own test) simply has no line.
class WalkthroughProgress extends InheritedWidget {
  const WalkthroughProgress({
    super.key,
    required this.section,
    required this.position,
    required this.count,
    required super.child,
  });

  /// The section's name, already translated.
  final String section;

  /// 1-based place of this page among the pages left in this run.
  final int position;
  final int count;

  static WalkthroughProgress? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WalkthroughProgress>();

  @override
  bool updateShouldNotify(WalkthroughProgress old) =>
      old.section != section || old.position != position || old.count != count;
}

/// The look of an explainer / question page of the first-setup walkthrough:
/// a dark glass panel in the middle with a gold edge, a title, a few lines,
/// optional [child] (a choice list, a picker), then the [actions] as
/// buttons. The first button has the remote's focus (the primary one when
/// there is one). Readable at 960x540 (a TV box) and 360x640 (a phone): the
/// panel scrolls when it doesn't fit, buttons stack on a narrow screen.
class WalkthroughCard extends StatelessWidget {
  const WalkthroughCard({
    super.key,
    required this.title,
    required this.body,
    this.picture,
    this.child,
    required this.actions,
  });

  final String title;
  final String body;

  /// Above the title (an icon, a logo). Kept small.
  final Widget? picture;

  /// Between the body and the buttons.
  final Widget? child;
  final List<WalkthroughAction> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final progress = WalkthroughProgress.maybeOf(context);
    final focusIndex = actions.indexWhere((a) => a.primary);
    final first = focusIndex < 0 ? 0 : focusIndex;
    // A Scaffold: a snackbar from a screen the walkthrough opened (Add
    // Playlist's "Playlist added.") shows here when it comes back.
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Padding(
          // Apple TV: clear of the TV's edges (TvCanvas reports no padding).
          padding: EdgeInsets.symmetric(vertical: walkthroughSafeMargin),
          child: LayoutBuilder(builder: (context, constraints) {
            final narrow = constraints.maxWidth < 600 ||
                MediaQuery.textScalerOf(context).scale(16) > 20;
            final short = constraints.maxHeight < 600;
            final buttons = [
              for (var i = 0; i < actions.length; i++)
                ModeButton(
                  key: ValueKey('walkthrough-action-$i'),
                  label: actions[i].label,
                  selected: false,
                  autofocus: i == first,
                  onTap: actions[i].onTap,
                ),
            ];
            return Column(
              children: [
                if (progress != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, short ? 10 : 18, 16, 0),
                    child: _ProgressLine(progress: progress),
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                        horizontal: narrow ? 14 : 32,
                        vertical: short ? 10 : 24),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          minHeight: constraints.maxHeight -
                              (progress != null ? 60 : 0) -
                              (short ? 20 : 48)),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: Container(
                            padding: EdgeInsets.fromLTRB(
                                narrow ? 18 : 30,
                                short ? 18 : 26,
                                narrow ? 18 : 30,
                                short ? 18 : 24),
                            decoration: BoxDecoration(
                              color: const Color(0xF0121212),
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(
                                  color:
                                      scheme.primary.withValues(alpha: 0.55)),
                            ),
                            child: FocusTraversalGroup(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (picture != null) ...[
                                    Center(
                                      child: SizedBox(
                                        height: short ? 56 : 72,
                                        child: picture,
                                      ),
                                    ),
                                    SizedBox(height: short ? 10 : 16),
                                  ],
                                  Semantics(
                                    header: true,
                                    child: Text(
                                      title,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          color: Colors.white,
                                          fontSize: short ? 21 : 24,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                  if (body.isNotEmpty) ...[
                                    SizedBox(height: short ? 8 : 12),
                                    Text(
                                      body,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 15,
                                          height: 1.35),
                                    ),
                                  ],
                                  if (child != null) ...[
                                    SizedBox(height: short ? 12 : 18),
                                    child!,
                                  ],
                                  if (buttons.isNotEmpty) ...[
                                    SizedBox(height: short ? 16 : 24),
                                    if (narrow)
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          for (var i = 0;
                                              i < buttons.length;
                                              i++) ...[
                                            if (i > 0)
                                              const SizedBox(height: 10),
                                            buttons[i],
                                          ],
                                        ],
                                      )
                                    else
                                      // Same height for every button when a
                                      // label wraps (a longer translation).
                                      IntrinsicHeight(
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            for (var i = 0;
                                                i < buttons.length;
                                                i++) ...[
                                              if (i > 0)
                                                const SizedBox(width: 12),
                                              Expanded(child: buttons[i]),
                                            ],
                                          ],
                                        ),
                                      ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.progress});
  final WalkthroughProgress progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeFocus(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              '${progress.section} · ${progress.position} / ${progress.count}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: scheme.primary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 96,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: progress.count == 0
                    ? 0
                    : progress.position / progress.count,
                minHeight: 3,
                backgroundColor: Colors.white12,
                color: scheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
