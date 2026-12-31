import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/title_info.dart';
import '../models/trailer.dart';
import '../utils/desktop_platform.dart';
import 'archive_discovery_service.dart';
import 'storage_service.dart';

/// Looks up one title when its page opens, with the viewer's own TMDB key.
/// Nothing is written to the catalog: a wrong match is gone with the page's
/// setting, and the rows never change.
class TitleInfoService {
  TitleInfoService({http.Client? client}) : _client = client ?? http.Client() {
    _ids = ArchiveDiscoveryService(client: _client);
  }
  static final instance = TitleInfoService();

  final http.Client _client;
  late final ArchiveDiscoveryService _ids;
  final _titles = <String, Future<TitleInfo?>>{};
  final _seasons = <String, Future<Map<int, EpisodeTitleInfo>>>{};

  /// The saved choice, or the app's own language.
  static String languageOf(String? saved) {
    if (kTitleInfoLanguages.containsKey(saved)) return saved!;
    return kTitleInfoLanguages.keys
            .where((tag) => tag.startsWith('${L10n.code}-'))
            .where((tag) => tag != 'pt-BR')
            .firstOrNull ??
        'en-US';
  }

  static bool isEnglish(String language) => language.startsWith('en');

  /// The two Portuguese and the two Spanish stand in for each other.
  static const _sibling = {
    'pt-PT': 'pt-BR',
    'pt-BR': 'pt-PT',
    'es-ES': 'es-MX',
    'es-MX': 'es-ES',
  };

  Future<Map> _get(String path, String key, String language,
      [Map<String, String> extra = const {}]) async {
    for (var attempt = 0;; attempt++) {
      final response = await _client
          .get(Uri.https('api.themoviedb.org', '/3/$path',
              {'api_key': key, 'language': language, ...extra}))
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 429 && attempt == 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      if (response.statusCode == 404) return const {};
      if (response.statusCode != 200) {
        // Never the exception itself: its address holds the key.
        throw StateError('TMDB HTTP ${response.statusCode}');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      return data is Map ? data : const {};
    }
  }

  static String? _text(Object? raw) {
    final text = raw is String ? raw.trim() : '';
    return text.isEmpty ? null : text;
  }

  static String? _image(Object? path, String size) =>
      path is String && path.startsWith('/')
          ? 'https://image.tmdb.org/t/p/$size$path'
          : null;

  static int? _minutes(Object? raw) =>
      raw is num && raw > 0 ? raw.round() : null;

  static int? _yearOf(Object? date) => date is String && date.length >= 4
      ? int.tryParse(date.substring(0, 4))
      : null;

  /// Trailers first, then teasers; official ones before the others.
  static List<String> _videos(Map data, String code) {
    final videos = data['videos'];
    final rows = [
      for (final v in videos is Map && videos['results'] is List
          ? videos['results'] as List
          : const [])
        if (v is Map &&
            v['iso_639_1'] == code &&
            '${v['site']}'.toLowerCase() == 'youtube' &&
            const ['Trailer', 'Teaser'].contains(v['type']))
          v
    ];
    int rank(Map v) =>
        (v['type'] == 'Trailer' ? 0 : 2) + (v['official'] == true ? 0 : 1);
    final order = [for (var i = 0; i < rows.length; i++) i]
      ..sort((a, b) => switch (rank(rows[a]) - rank(rows[b])) {
            0 => a - b,
            final d => d,
          });
    return [
      for (final i in order)
        if (TrailerLinks.videoId(rows[i]['key']) case final id?) id
    ].take(3).toList();
  }

  static final _id = RegExp(r'^[1-9]\d*$');

  /// [title] is the provider's name. [tmdbId] is the provider's own number:
  /// believed unless [year] (from the name or the provider) says another
  /// film. Without one, one exact name + year match or nothing.
  Future<TitleInfo?> title(
      {required String title,
      required bool series,
      required String key,
      required String language,
      String? tmdbId,
      int? year}) {
    final cacheKey =
        jsonEncode([title, series, language, tmdbId, year, key.hashCode]);
    if (_titles[cacheKey] case final known?) return known;
    if (_titles.length >= 40) _titles.remove(_titles.keys.first);
    final clock = Stopwatch()..start();
    final found = _title(title, series, key, language, tmdbId, year);
    _titles[cacheKey] = found;
    return found.then((info) {
      debugPrint('TitleInfo: ${series ? 'show' : 'movie'} '
          'tmdb=${info?.tmdbId ?? '-'} $language '
          'text=${info?.overview != null ? 'yes' : info?.englishOverview != null ? 'en' : 'no'} '
          'trailers=${info?.trailers.length ?? 0}+${info?.englishTrailers.length ?? 0} '
          '${clock.elapsedMilliseconds} ms');
      return info;
    }, onError: (Object e) {
      // Asked again next time.
      _titles.remove(cacheKey);
      debugPrint('TitleInfo: no answer '
          '(${e is StateError ? e.message : e.runtimeType})');
      return null;
    });
  }

  Future<TitleInfo?> _title(String title, bool series, String key,
      String language, String? tmdbId, int? year) async {
    final type = series ? 'tv' : 'movie';
    final code = language.split('-').first;
    final extra = {
      'append_to_response': 'videos',
      'include_video_language': isEnglish(language) ? 'en' : '$code,en',
    };
    var data = const {};
    var id = _id.hasMatch(tmdbId ?? '') ? tmdbId! : null;
    if (id != null) {
      data = await _get('$type/$id', key, language, extra);
      final theirs = _yearOf(data[series ? 'first_air_date' : 'release_date']);
      // A year off is a festival or a late release; more is another title.
      // A show's name can carry the year of its newest season.
      final wrong = data['id'] == null ||
          (!series &&
              year != null &&
              theirs != null &&
              (theirs - year).abs() > 1);
      if (wrong) id = null;
    }
    if (id == null) {
      final meta = ArchiveMeta(
          id: 'iptv:',
          name: title,
          type: series ? ArchiveType.series : ArchiveType.movie,
          year: year?.toString());
      id = await _ids.tmdbIdFor(meta, key, language);
      // TMDB answers with the name in that language and the original one:
      // a provider's English name of a Japanese film is in neither.
      if (id == null && !isEnglish(language)) {
        id = await _ids.tmdbIdFor(meta, key, 'en-US');
      }
      if (id == null) return null;
      data = await _get('$type/$id', key, language, extra);
      if (data['id'] == null) return null;
    }
    var overview = _text(data['overview']);
    final trailers = _videos(data, code);
    if (overview == null && _sibling[language] != null) {
      overview = _text(
          (await _get('$type/$id', key, _sibling[language]!))['overview']);
    }
    String? englishOverview;
    var englishTrailers =
        isEnglish(language) ? const <String>[] : _videos(data, 'en');
    if (!isEnglish(language) &&
        (overview == null || (trailers.isEmpty && englishTrailers.isEmpty))) {
      final english = await _get(
          '$type/$id', key, 'en-US', const {'append_to_response': 'videos'});
      if (overview == null) englishOverview = _text(english['overview']);
      if (englishTrailers.isEmpty) englishTrailers = _videos(english, 'en');
    }
    final rating = data['vote_average'];
    final runTimes = data['episode_run_time'];
    final last = data['last_episode_to_air'];
    return TitleInfo(
      tmdbId: id,
      overview: overview,
      englishOverview: englishOverview,
      genres: [
        for (final g
            in data['genres'] is List ? data['genres'] as List : const [])
          if (g is Map)
            if (_text(g['name']) case final name?) name
      ],
      posterUrl: _image(data['poster_path'], 'w500'),
      backdropUrl: _image(data['backdrop_path'], 'w1280'),
      runtimeMinutes: series
          ? _minutes(runTimes is List ? runTimes.firstOrNull : null) ??
              _minutes(last is Map ? last['runtime'] : null)
          : _minutes(data['runtime']),
      rating: rating is num && rating > 0 ? rating.toStringAsFixed(1) : null,
      trailers: trailers,
      englishTrailers: englishTrailers,
    );
  }

  /// TMDB names an episode it has no name for "Folge 3", "3. Bölüm", "第 3 集":
  /// one word and its number. That is no name.
  static bool isPlaceholderName(String name, int number) => RegExp(
          '^(?:\\p{L}+\\.?\\s*#?$number|$number\\.?\\s*\\p{L}+|第\\s*$number\\s*\\p{L}+)\$',
          unicode: true)
      .hasMatch(name.trim());

  /// Season [season]'s episodes by number, or an empty map when the provider
  /// counts them another way: [provider] is its numbers with their air dates
  /// (null = not known), so number 14 of a 10-episode season, or dates weeks
  /// apart, means the names would land on the wrong episodes.
  Future<Map<int, EpisodeTitleInfo>> season(
      {required String tmdbId,
      required int season,
      required String key,
      required String language,
      required Map<int, String?> provider}) async {
    if (provider.isEmpty) return const {};
    final cacheKey = '$tmdbId|$season|$language|${key.hashCode}';
    if (!_seasons.containsKey(cacheKey) && _seasons.length >= 40) {
      _seasons.remove(_seasons.keys.first);
    }
    final Map<int, EpisodeTitleInfo> found;
    try {
      found =
          await (_seasons[cacheKey] ??= _season(tmdbId, season, key, language));
    } catch (e) {
      _seasons.remove(cacheKey);
      debugPrint('TitleInfo: no season answer '
          '(${e is StateError ? e.message : e.runtimeType})');
      return const {};
    }
    final fits = sameNumbering(provider, found);
    debugPrint('TitleInfo: season $season of tmdb=$tmdbId '
        '${found.length} episodes, provider ${provider.length}'
        '${fits ? '' : ', counted another way: not used'}');
    return fits ? found : const {};
  }

  @visibleForTesting
  static bool sameNumbering(
      Map<int, String?> provider, Map<int, EpisodeTitleInfo> tmdb) {
    if (tmdb.isEmpty) return false;
    final last = tmdb.keys.reduce((a, b) => a > b ? a : b);
    if (provider.keys.any((n) => n > last)) return false;
    var compared = 0, apart = 0;
    for (final MapEntry(key: number, value: date) in provider.entries) {
      final ours = DateTime.tryParse(date ?? '');
      final theirs = DateTime.tryParse(tmdb[number]?.airDate ?? '');
      if (ours == null || theirs == null) continue;
      compared++;
      if (ours.difference(theirs).inDays.abs() > 7) apart++;
    }
    return apart * 2 <= compared;
  }

  Future<Map<int, EpisodeTitleInfo>> _season(
      String tmdbId, int season, String key, String language) async {
    Future<Map<int, Map>> episodes(String language) async {
      final data = await _get('tv/$tmdbId/season/$season', key, language);
      return {
        for (final e
            in data['episodes'] is List ? data['episodes'] as List : const [])
          if (e is Map && e['episode_number'] is num)
            (e['episode_number'] as num).toInt(): e
      };
    }

    String? nameOf(Map? e, int number) {
      final name = _text(e?['name']);
      return name == null || isPlaceholderName(name, number) ? null : name;
    }

    bool lacks(Map<int, Map> rows) => rows.entries.any((e) =>
        _text(e.value['overview']) == null || nameOf(e.value, e.key) == null);

    final own = await episodes(language);
    final near = _sibling[language] != null && lacks(own)
        ? await episodes(_sibling[language]!)
        : const <int, Map>{};
    final english = !isEnglish(language) && lacks(own)
        ? await episodes('en-US')
        : const <int, Map>{};
    return {
      for (final MapEntry(key: n, value: e) in own.entries)
        n: EpisodeTitleInfo(
          name: nameOf(e, n) ?? nameOf(near[n], n),
          englishName: nameOf(english[n], n),
          overview: _text(e['overview']) ?? _text(near[n]?['overview']),
          englishOverview: _text(english[n]?['overview']),
          stillUrl: _image(e['still_path'], 'w300'),
          airDate: _text(e['air_date']),
          runtimeMinutes: _minutes(e['runtime']),
        )
    };
  }
}

/// One page's lookup. Waiting is short: with TMDB first the provider's text is
/// held back for at most [patience], so it doesn't show and then change.
class TitleInfoLoader {
  TitleInfoLoader(StorageService storage,
      {required this.onChanged, TitleInfoService? service, bool enabled = true})
      : _service = service ?? TitleInfoService.instance,
        _key = (storage.getTmdbApiKey() ?? '').trim(),
        mode = enabled ? storage.getTitleInfo() : TitleInfoMode.off,
        language = TitleInfoService.languageOf(storage.getTitleInfoLanguage()) {
    if (active) {
      // The provider's own answer can take long: not longer than this.
      _patience = Timer(const Duration(seconds: 3), _giveUpWaiting);
    }
  }

  static const patience = Duration(milliseconds: 1500);

  final VoidCallback onChanged;
  final TitleInfoService _service;
  final String _key;
  final TitleInfoMode mode;
  final String language;
  Timer? _patience;
  bool _started = false, _done = false, _disposed = false;

  /// The answer came after the page stopped waiting: its trailers no longer
  /// replace one that may be playing.
  bool _late = false;
  TitleInfo? info;
  Map<int, Map<int, EpisodeTitleInfo>> _episodes = const {};

  bool get active => mode != TitleInfoMode.off && _key.isNotEmpty;
  bool get _waiting => active && !_done;

  /// The provider's text would be replaced in a moment.
  bool get holdText => _waiting && mode == TitleInfoMode.first;

  /// A trailer started now could be replaced by one in the viewer's language.
  /// [provider]: the ones it sends, as far as known.
  bool holdTrailer(List<String>? provider) =>
      _waiting &&
      (mode == TitleInfoMode.first ||
          (!TitleInfoService.isEnglish(language) &&
              (provider ?? const []).isEmpty));

  void _giveUpWaiting() {
    if (_disposed || _done) return;
    _done = true;
    _late = true;
    onChanged();
  }

  Future<void> load(
      {required String title,
      required bool series,
      String? tmdbId,
      int? year}) async {
    if (!active || _started || _disposed) return;
    _started = true;
    if (!_done) {
      _patience?.cancel();
      _patience = Timer(patience, _giveUpWaiting);
    }
    final found = await _service.title(
        title: title,
        series: series,
        key: _key,
        language: language,
        tmdbId: tmdbId,
        year: year);
    if (_disposed) return;
    _patience?.cancel();
    _done = true;
    info = found;
    onChanged();
  }

  /// [provider]: see [TitleInfoService.season].
  Future<void> loadSeason(int season, Map<int, String?> provider) async {
    final id = info?.tmdbId;
    if (!active || id == null || _episodes.containsKey(season)) return;
    _episodes = {..._episodes, season: const {}};
    final found = await _service.season(
        tmdbId: id,
        season: season,
        key: _key,
        language: language,
        provider: provider);
    if (_disposed || found.isEmpty) return;
    _episodes = {..._episodes, season: found};
    onChanged();
  }

  EpisodeTitleInfo? episode(int? season, int? number) =>
      number == null ? null : _episodes[season]?[number];

  /// Before the add-ons and Cinemeta. Apple TV can't play these: an add-on's
  /// own trailer file can.
  List<String> trailers(List<String> provider) {
    final own = _late ||
            isAppleTv ||
            (mode == TitleInfoMode.fill && TitleInfoService.isEnglish(language))
        ? const <String>[]
        : info?.trailers ?? const <String>[];
    return mode == TitleInfoMode.first
        ? [...own, ...provider]
        : [...provider, ...own];
  }

  /// When nothing else has a trailer.
  List<String> get lastTrailers =>
      isAppleTv ? const [] : [...?info?.trailers, ...?info?.englishTrailers];

  void dispose() {
    _disposed = true;
    _patience?.cancel();
  }
}
