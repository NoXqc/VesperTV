// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

part of 'on_demand_screen.dart';

/// Movies / TV Shows like the Media Hub on a phone (owner, 2026-12-27: "Yes
/// add it to the phones too and I'd do big pictures for vod"): the tab's page
/// over the bottom pill, big pictures taking turns on top, then the rows as
/// posters. A phone on its side gets the same as a page ([OnDemandScreen]).
class OnDemandPhonePage extends StatefulWidget {
  const OnDemandPhonePage(
      {super.key, required this.type, required this.onCategories});

  final ArchiveType type;
  final VoidCallback onCategories;

  @override
  State<OnDemandPhonePage> createState() => _OnDemandPhonePageState();
}

class _OnDemandPhonePageState extends _OnDemandState<OnDemandPhonePage>
    with _PhoneRows<OnDemandPhonePage> {
  @override
  ArchiveType get _firstType => widget.type;
  @override
  bool get _bothTypes => false;

  @override
  Widget build(BuildContext context) =>
      _phoneRows(_rowsNow(), onCategories: widget.onCategories);
}

mixin _PhoneRows<W extends StatefulWidget> on _OnDemandState<W> {
  final _phoneScroll = ScrollController();
  List<ArchiveMeta> _slides = const [];

  /// What they are ("Trending now").
  String _slidesName = '';

  static const _header = 44.0;
  static const _buttons = 52.0;

  @override
  void dispose() {
    _phoneScroll.dispose();
    super.dispose();
  }

  /// The big pictures: what is trending, else the first row with pictures.
  /// The same list as long as the titles are, so it doesn't start over.
  List<ArchiveMeta> _slidesOf(List<ArchiveRow> rows) {
    var now = const <ArchiveMeta>[];
    for (final id in [
      OnDemandLists.trending,
      OnDemandLists.popular,
      _OnDemandState._newestId
    ]) {
      final row = rows.where((r) => r.catalog.id == id).firstOrNull;
      if (row == null) continue;
      final pictures = [
        for (final m in row.items)
          if (m.backgroundUrl != null) m
      ].take(HubSpotlight.maxSlides).toList();
      if (pictures.length < 3) continue;
      now = pictures;
      _slidesName = _names[row.key] ?? row.catalog.name;
      break;
    }
    final same = now.length == _slides.length &&
        Iterable<int>.generate(now.length).every((i) =>
            now[i].id == _slides[i].id && now[i].type == _slides[i].type);
    return _slides = same ? _slides : now;
  }

  /// The row and place of a slide's title.
  (ArchiveRow, int)? _placeOf(ArchiveMeta meta) {
    for (final row in _rows ?? const <ArchiveRow>[]) {
      if (!_expands(row)) continue;
      final i = row.items.indexWhere((m) => m.id == meta.id);
      if (i >= 0) return (row, i);
    }
    return null;
  }

  Future<void> _playSlide(ArchiveMeta meta) async {
    final place = _placeOf(meta);
    if (place == null || _opening) return;
    if (_type != ArchiveType.movie) return _open(place.$1, place.$2);
    _opening = true;
    try {
      final o = await _resolve(_at(place.$1, place.$2));
      if (!mounted) return;
      o is Channel ? await _playMovie(o) : _gone();
    } finally {
      _opening = false;
    }
  }

  Widget _phoneRows(List<ArchiveRow> rows, {VoidCallback? onCategories}) {
    final look = PosterLook.current;
    PosterLook.followText(context);
    final wide = context.select<AppPreferences, bool>((p) => p.wideCards);
    // Tabs > What's New is these tabs' own; What's New slideshow, under this
    // page's look, is the Media Hub's too (owner, 2026-12-27: he tried both
    // and neither took it away).
    final slideshow = context
        .select<AppPreferences, bool>((p) => !p.hideWhatsNew && p.hubWhatsNew);
    final fit = wide ? PosterLook.phoneWideRowFit : 1.15;
    final cardWidth = (wide ? look.wideStyleWidth : look.width) * fit;
    final posterHeight =
        (wide ? look.wideStylePosterHeight : look.posterHeight) * fit;
    final cardHeight = (wide ? look.wideStyleHeight : look.height) * fit;
    final slot = cardWidth + look.gap;
    // The focused / pressed card's zoom has room.
    final rowExtent = _header + cardHeight + 14;

    if (rows.isEmpty) {
      return Column(children: [
        _phoneButtons(rows, onCategories, rowExtent, 0),
        Expanded(child: _empty()),
      ]);
    }
    return LayoutBuilder(builder: (context, box) {
      final slides = slideshow ? _slidesOf(rows) : const <ArchiveMeta>[];
      final picture = slides.isEmpty
          ? 0.0
          // The screen's height, not the page's: the pill's Movies | Series
          // comes and goes.
          : math.min((box.maxWidth * 1.05).clamp(260.0, 440.0),
              math.max(230.0, MediaQuery.sizeOf(context).height * 0.52));
      final above = picture + _buttons;
      final coming = _listsIn && _all[_type] == null;
      return ListView.builder(
        controller: _phoneScroll,
        padding: EdgeInsets.only(bottom: 16 + PhonePillInset.of(context)),
        itemCount: 2 + rows.length + (coming ? 1 : 0),
        itemExtentBuilder: (i, _) => switch (i) {
          0 => picture,
          1 => _buttons,
          _ => i < 2 + rows.length + (coming ? 1 : 0) ? rowExtent : null,
        },
        itemBuilder: (context, i) => switch (i) {
          0 => slides.isEmpty
              ? const SizedBox.shrink()
              : HubSpotlight(
                  key: ValueKey('on-demand-slides-${_type.wire}'),
                  items: slides,
                  height: picture,
                  compact: true,
                  badge: _slidesName,
                  onOpen: (meta) {
                    final place = _placeOf(meta);
                    if (place != null) unawaited(_open(place.$1, place.$2));
                  },
                  onPlay: _playSlide,
                  findTrailer: CardTrailer.canFindForSlides
                      ? (meta) => CardTrailer.findForSlide(
                          context, meta, HubDigitalReleases.source)
                      : null,
                  trailerFor: CardTrailer.slideCanHave,
                ),
          1 => _phoneButtons(rows, onCategories, rowExtent, above),
          _ when i - 2 < rows.length => _phoneRow(rows[i - 2],
              wide: wide,
              cardWidth: cardWidth,
              posterHeight: posterHeight,
              cardHeight: cardHeight,
              slot: slot),
          _ => _allComing(),
        },
      );
    });
  }

  /// All, while its titles are read: once it comes into view.
  Widget _allComing() {
    unawaited(_readAll());
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
          height: _header,
          child: Align(
              alignment: Alignment.centerLeft, child: _phoneTitle(_allName))),
      const Expanded(child: Center(child: CircularProgressIndicator())),
    ]);
  }

  /// In line with the cards, which have their own padding.
  Widget _phoneTitle(String name) => Padding(
        padding: EdgeInsets.only(left: PosterLook.current.gap / 2),
        child: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700)),
      );

  Widget _phoneButtons(List<ArchiveRow> rows, VoidCallback? onCategories,
      double rowExtent, double above) {
    Widget button(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              side: const BorderSide(color: Colors.white24),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              shape: const StadiumBorder(),
            ),
            onPressed: onTap,
            icon: Icon(icon, size: 18),
            label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SizedBox(
        height: _buttons - 12,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          button(
              Icons.theater_comedy_outlined,
              tr('Genres'),
              () => _pickGenre((key) {
                    final now = _rows ?? const <ArchiveRow>[];
                    final r = now.indexWhere((row) => row.key == key);
                    if (r < 0 || !_phoneScroll.hasClients) return;
                    _phoneScroll.animateTo(
                        math.min(above + r * rowExtent,
                            _phoneScroll.position.maxScrollExtent),
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOutCubic);
                  })),
          if (onCategories != null) ...[
            const SizedBox(width: 10),
            button(
                Icons.view_list_outlined, tr('All categories'), onCategories),
          ],
          const SizedBox(width: 10),
          IconButton(
            tooltip: tr('Customize rows'),
            style: IconButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              side: const BorderSide(color: Colors.white24),
            ),
            onPressed: _customizeRows,
            icon: const Icon(Icons.tune, size: 18),
          ),
        ]),
      ),
    );
  }

  Widget _phoneRow(ArchiveRow row,
      {required bool wide,
      required double cardWidth,
      required double posterHeight,
      required double cardHeight,
      required double slot}) {
    final all = row.catalog.id == _OnDemandState._allId ? _all[_type] : null;
    final name = _names[row.key] ?? row.catalog.name;
    return Column(
      key: ValueKey(row.key),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: _header,
          child: Row(children: [
            Expanded(
                child: _phoneTitle(all == null
                    ? name
                    : '$name   ·   ${tr('{n} titles', {
                            'n': all.keys.length
                          })}')),
            if (_expands(row))
              TextButton.icon(
                onPressed: () => _expand(row),
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.chevron_right, size: 20),
                label: Text(tr('Expand')),
              ),
          ]),
        ),
        SizedBox(
          height: cardHeight,
          child: ListView.builder(
            // Another order starts at its first title again.
            key: PageStorageKey('on-demand-${row.key}-${all?.sort.name ?? ''}'),
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemExtent: slot,
            itemCount: row.items.length,
            itemBuilder: (_, i) {
              if (all != null && i >= row.items.length - 12) {
                more(row).then((came) {
                  if (came && mounted) setState(() {});
                });
              }
              final meta = row.items[i];
              final says = cardOf(row, i);
              return PosterCard(
                title: meta.name,
                imageUrl: meta.posterUrl,
                rating: meta.rating,
                progressFraction: says.progress,
                isFavorite: says.favorite,
                tag: says.tag,
                tagStrong: says.tagStrong,
                cardWidth: cardWidth,
                cardPosterHeight: posterHeight,
                wideStyle: wide,
                backdropUrl: wide ? meta.backgroundUrl : null,
                onTap: () => _open(row, i),
                onToggleFavorite: () => _hold(row, i),
                onFocusGained: () {},
              );
            },
          ),
        ),
      ],
    );
  }
}
