// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../l10n/l10n.dart';
import '../services/playlist_manager.dart';

/// What to say when Organize like another playlist can't run.
String likeProblemText(LikeProblem problem) => switch (problem) {
      LikeProblem.kids => tr('A Kids profile can\'t do this.'),
      LikeProblem.off => tr('Turn on both playlists for this profile first.'),
      LikeProblem.empty => tr(
          'There is nothing to compare yet. Update the content of both playlists first.'),
    };
