/// Settings > Media Hub > TMDB > Title info: what TMDB does on the page of a
/// movie or show from a playlist (Amr Mondy, Discord suggestion, 2026-12-30).
enum TitleInfoMode {
  /// The provider's own information only.
  off,

  /// TMDB only where the provider sends nothing.
  fill,

  /// TMDB in the chosen language first, the provider's for the rest.
  first;

  static TitleInfoMode parse(String? id) =>
      values.where((m) => m.name == id).firstOrNull ?? fill;

  /// Which text shows: [tmdb] is in the chosen language, [english] TMDB's
  /// English one, used only when neither of the others exists.
  T? pick<T extends Object>(T? provider, T? tmdb, [T? english]) =>
      switch (this) {
        off => provider,
        fill => provider ?? tmdb ?? english,
        first => tmdb ?? provider ?? english,
      };
}

/// Languages offered under Title info language, in their own names: TMDB's
/// `language` form (https://developer.themoviedb.org/docs/languages).
const kTitleInfoLanguages = <String, String>{
  'en-US': 'English',
  'ar-SA': 'العربية',
  'bg-BG': 'Български',
  'cs-CZ': 'Čeština',
  'da-DK': 'Dansk',
  'de-DE': 'Deutsch',
  'el-GR': 'Ελληνικά',
  'es-ES': 'Español (España)',
  'es-MX': 'Español (Latinoamérica)',
  'fa-IR': 'فارسی',
  'fi-FI': 'Suomi',
  'fr-FR': 'Français',
  'he-IL': 'עברית',
  'hi-IN': 'हिन्दी',
  'hr-HR': 'Hrvatski',
  'hu-HU': 'Magyar',
  'id-ID': 'Bahasa Indonesia',
  'it-IT': 'Italiano',
  'ja-JP': '日本語',
  'ko-KR': '한국어',
  'nl-NL': 'Nederlands',
  'no-NO': 'Norsk',
  'pl-PL': 'Polski',
  'pt-BR': 'Português (Brasil)',
  'pt-PT': 'Português (Portugal)',
  'ro-RO': 'Română',
  'ru-RU': 'Русский',
  'sk-SK': 'Slovenčina',
  'sr-RS': 'Српски',
  'sv-SE': 'Svenska',
  'th-TH': 'ไทย',
  'tr-TR': 'Türkçe',
  'uk-UA': 'Українська',
  'vi-VN': 'Tiếng Việt',
  'zh-CN': '中文 (简体)',
  'zh-TW': '中文 (繁體)',
};

/// What TMDB has for one movie or show. The `english` ones are filled in only
/// when the chosen language has none.
class TitleInfo {
  const TitleInfo({
    required this.tmdbId,
    this.overview,
    this.englishOverview,
    this.genres = const [],
    this.posterUrl,
    this.backdropUrl,
    this.runtimeMinutes,
    this.rating,
    this.trailers = const [],
    this.englishTrailers = const [],
  });

  final String tmdbId;
  final String? overview, englishOverview;
  final List<String> genres;
  String? get genre => genres.isEmpty ? null : genres.join(', ');
  final String? posterUrl, backdropUrl;
  final int? runtimeMinutes;
  final String? rating;

  /// Video ids.
  final List<String> trailers, englishTrailers;
}

class EpisodeTitleInfo {
  const EpisodeTitleInfo({
    this.name,
    this.englishName,
    this.overview,
    this.englishOverview,
    this.stillUrl,
    this.airDate,
    this.runtimeMinutes,
  });

  final String? name, englishName, overview, englishOverview, stillUrl;
  final String? airDate;
  final int? runtimeMinutes;
}
