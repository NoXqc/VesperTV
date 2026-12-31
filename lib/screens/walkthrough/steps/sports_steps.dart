// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../services/app_preferences.dart';
import '../../../services/sports_follows.dart';
import '../../../services/sports_service.dart';
import '../../../services/storage_service.dart';
import '../../../services/viewer_profile_service.dart';
import '../../../utils/constants.dart';
import '../../../utils/tv_theme.dart';
import '../../sports_league_manager_screen.dart';
import '../../sports_my_teams_screen.dart';
import '../walkthrough_card.dart';
import '../walkthrough_coach.dart';
import '../walkthrough_step.dart';

// The Sports Trak part of the first-setup walkthrough (owner, 2026-12-11):
// what it does, the leagues (the real League manager), where it opens, and
// My Teams (the real page). Never on a kids profile or with Sports Trak off.

/// The pages of the sports section, in order.
List<WalkthroughStep> sportsWalkthroughSteps() => const [
      SportsLeaguesStep(),
      SportsOpenStep(),
      SportsTeamsStep(),
    ];

bool _sportsHere(BuildContext context) =>
    !context.read<ViewerProfileService>().isActiveRestricted &&
    !context.read<AppPreferences>().sportsTabHidden;

/// A card on what Sports Trak does, then the League manager with a coach line.
class SportsLeaguesStep extends WalkthroughStep {
  const SportsLeaguesStep();
  @override
  String get id => 'sports_leagues';
  @override
  String get section => 'sports';
  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _sportsHere(context);
  @override
  Widget build(BuildContext context, WalkthroughHost host) => WalkthroughCard(
        title: AppConstants.sportsTabName,
        body: tr(
            'Live scores, schedules and standings for the leagues you follow, with the channel showing each game. Choose the leagues you want to see.'),
        picture: const Icon(Icons.sports_score, size: 56),
        actions: [
          WalkthroughAction(
              tr('Choose leagues'),
              () => host.openScreen(
                  MaterialPageRoute<bool>(
                      builder: (ctx) => withTvThemeIfNeeded(
                          ctx, (_) => const SportsLeagueManagerScreen())),
                  coach: walkthroughCoachLine(context,
                      remote: tr(
                          'Add leagues from the bank. OK shows or hides one of yours; hold OK to make it your favourite or send it back. Back when you are done.'),
                      touch: tr(
                          'Tap a league to show or hide it. Hold it to make it your favourite. Add more from the league bank.'))),
              primary: true),
          WalkthroughAction(tr('Next'), host.next),
          WalkthroughAction(tr('Skip this part'), host.skipSection),
        ],
      );
}

/// Open Sports Trak on All leagues, or on one favourite league (the same two
/// settings the League manager and Settings > Sports Trak change).
class SportsOpenStep extends WalkthroughStep {
  const SportsOpenStep();
  @override
  String get id => 'sports_open';
  @override
  String get section => 'sports';
  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _sportsHere(context);
  @override
  Widget build(BuildContext context, WalkthroughHost host) =>
      _SportsOpenPage(host: host);
}

class _SportsOpenPage extends StatefulWidget {
  const _SportsOpenPage({required this.host});
  final WalkthroughHost host;
  @override
  State<_SportsOpenPage> createState() => _SportsOpenPageState();
}

class _SportsOpenPageState extends State<_SportsOpenPage> {
  late final StorageService _storage = context.read<StorageService>();

  /// The league it opens on, or null = All leagues.
  late String? _open = _storage.getSportsOpenFavourite()
      ? favoriteSportsLeague(_storage)?.id
      : null;

  Future<void> _pick(String? id) async {
    setState(() => _open = id);
    if (id == null) {
      // Off = All leagues; a favourite keeps its star.
      await _storage.setSportsOpenFavourite(false);
    } else {
      await _storage.setSportsFavoriteLeague(id);
      await _storage.setSportsOpenFavourite(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final leagues = savedSportsLeagues(_storage);
    Widget choice(String label, bool selected, VoidCallback onTap) => Semantics(
        selected: selected,
        child: selected
            ? FilledButton.icon(
                onPressed: onTap,
                icon: const Icon(Icons.check, size: 18),
                label: Text(label))
            : OutlinedButton(onPressed: onTap, child: Text(label)));
    return WalkthroughCard(
      title: tr('Open Sports Trak on'),
      body: tr(
          'Start on all your leagues, or on one favourite league. You can change this any time in Settings.'),
      actions: [
        WalkthroughAction(tr('Next'), widget.host.next, primary: true),
      ],
      // Its own scroll: with many leagues the focused Next stays on screen.
      child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: (MediaQuery.sizeOf(context).height * 0.28)
                  .clamp(120.0, 260.0)),
          child: SingleChildScrollView(
              child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                choice(tr('All leagues'), _open == null, () => _pick(null)),
                for (final l in leagues)
                  choice(trSports(l.name), _open == l.id, () => _pick(l.id)),
              ]))),
    );
  }
}

/// My Teams: follow teams (the real page), skippable.
class SportsTeamsStep extends WalkthroughStep {
  const SportsTeamsStep();
  @override
  String get id => 'sports_teams';
  @override
  String get section => 'sports';
  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _sportsHere(context);
  @override
  Widget build(BuildContext context, WalkthroughHost host) => WalkthroughCard(
        title: tr('My Teams'),
        body: tr(
            'Follow your teams to see their next games and scores first, and get a reminder when they play.'),
        picture: const Icon(Icons.groups_2_outlined, size: 56),
        actions: [
          WalkthroughAction(tr('Choose my teams'), () => _open(context, host),
              primary: true),
          WalkthroughAction(tr('Next'), host.next),
        ],
      );

  Future<void> _open(BuildContext context, WalkthroughHost host) async {
    final storage = context.read<StorageService>();
    await host.openScreen(
        MaterialPageRoute<void>(
            builder: (ctx) => withTvThemeIfNeeded(
                ctx,
                (_) => SportsMyTeamsScreen(
                      leagues: savedSportsLeagues(storage),
                      follows: SportsFollows.load(storage),
                      hideScores: storage.getSportsHideScores(),
                      // No channel matching in the walkthrough: it is only
                      // about picking teams, games open in Sports Trak.
                      matchGames: (_) async => const {},
                      onActivate: (_, __) async {},
                      onMenu: (_, __) async {},
                    ))),
        coach: walkthroughCoachLine(context,
            remote: tr(
                'Add a team, then hold OK on a team in the standings to follow it. Back when you are done.'),
            touch: tr(
                'Tap Add team, pick a league, then tap a team in the standings to follow it.')));
  }
}
