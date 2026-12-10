// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// How a playlist's saved hidden groups (`StorageService.getHiddenGroups`)
/// name the tab a hide is on.
///
/// Until 2026-12 the set held bare titles for every tab, so hiding the
/// Movies category "Bollywood" also hid the TV Shows category "Bollywood"
/// (di5cord20, Discord). Now:
/// - a bare title = a Live TV group;
/// - [key] `'\u0001vod\u0001Bollywood'` / `'\u0001series\u0001Bollywood'` =
///   that Movies / TV Shows category;
/// - [mark] says the set is in this form. A set without it (saved by an
///   older build, or before this one) is read through [upgrade]: each bare
///   title also hides the Movies and TV Shows categories of that name,
///   exactly what it did before, and from then on each tab changes alone.
///
/// Older builds keep reading bare titles as before and ignore the rest
/// (no crash; a Movies / TV Shows hide made by a newer build doesn't show
/// there).
class GroupHides {
  GroupHides._();

  /// The set's Movies / TV Shows hides are per tab.
  static const mark = '\u0001tabs';

  static const _sep = '\u0001';

  /// What the saved set holds for [title] hidden on [type] ('tv', 'vod',
  /// 'series').
  static String key(String type, String title) =>
      type == 'vod' || type == 'series' ? '$_sep$type$_sep$title' : title;

  /// [saved] was left in the older form: a bare title and no [mark].
  static bool isOlder(Set<String> saved) =>
      !saved.contains(mark) && saved.any((t) => !t.startsWith(_sep));

  /// [saved] in the per-tab form ([mark] added; a bare title of an older
  /// set also hides that name's Movies / TV Shows categories). The same
  /// set when it already is.
  static Set<String> upgrade(Set<String> saved) {
    if (saved.contains(mark)) return saved;
    return {
      ...saved,
      for (final t in saved)
        if (!t.startsWith(_sep)) ...[key('vod', t), key('series', t)],
      mark,
    };
  }

  /// [hidden] (in the per-tab form) as it is saved: [mark] only beside a
  /// bare title (a set without one reads the same either way, and a kept
  /// empty set stays empty).
  static Set<String> forSaving(Set<String> hidden) {
    final out = {...hidden}..remove(mark);
    if (out.any((t) => !t.startsWith(_sep))) out.add(mark);
    return out;
  }

  /// [saved] is in the per-tab form: it has [mark], or a Movies / TV Shows
  /// key (older builds never wrote one; [forSaving] leaves the mark out of
  /// a set without a bare title).
  static bool _perTab(Set<String> saved) =>
      saved.contains(mark) || saved.any((t) => t.startsWith(_sep));

  /// The titles hidden on [type] in [saved] as stored (any form).
  static Iterable<String> titlesOn(String type, Set<String> saved) =>
      _perTab(saved) || type == 'tv'
          ? titlesIn(type, saved)
          : saved.where((t) => !t.startsWith(_sep));

  /// The titles hidden on [type] in [hidden], a set already in the per-tab
  /// form: the session's, which holds no [mark].
  static Iterable<String> titlesIn(String type, Set<String> hidden) {
    if (type != 'vod' && type != 'series') {
      return hidden.where((t) => !t.startsWith(_sep) && t != mark);
    }
    final prefix = '$_sep$type$_sep';
    return [
      for (final t in hidden)
        if (t.startsWith(prefix)) t.substring(prefix.length)
    ];
  }

  /// How many group names [saved] hides on any tab (a count shown to the
  /// viewer; an older set's bare title counts once, as it always did).
  static int count(Set<String> saved) => {
        for (final type in const ['tv', 'vod', 'series'])
          ...titlesOn(type, saved)
      }.length;
}
