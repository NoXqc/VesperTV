/// Sports TV networks, for Sports Trak › Channels: which of a playlist's
/// channels belong to one network (TSN 1–5 and every quality copy = one
/// "TSN" card), which row it sits in, and which sports it carries.
///
/// Owner, 2026-10-22: the first Channels page was a plain list, and the
/// hockey filter missed TSN, ESPN, Sportsnet, TVA Sports and RDS — a sport
/// was only known when the channel's own name said "NHL"/"HOCKEY". A
/// multi-sport network now counts for every sport ([SportsNetwork.sports]
/// null), a league network only for its own.
library;

import '../models/channel.dart';

enum SportsNetworkKind { league, sports, regional }

class SportsNetwork {
  const SportsNetwork(this.id, this.name, this.kind, this.pattern,
      {this.sports});

  final String id;
  final String name;
  final SportsNetworkKind kind;

  /// Matched against the upper-cased channel name (region tag included).
  final String pattern;

  /// The sports it shows; null = all of them (a general sports network).
  final Set<String>? sports;

  RegExp get regex => _regexes[id] ??= RegExp(pattern);
  static final _regexes = <String, RegExp>{};

  /// The network's own brand logo (tv-logo/tv-logos on GitHub, through the
  /// jsDelivr CDN), not a provider's channel logo: an ESPN card showed
  /// "ESPN 8 The Ocho" because that was its first channel (user photo,
  /// 2026-10-23). Null = no clean generic logo there; the card keeps the
  /// channel's.
  String? get logoUrl => switch (_kNetworkLogos[id]) {
        final path? => '$_logoBase/$path',
        null => null,
      };
}

const _logoBase = 'https://cdn.jsdelivr.net/gh/tv-logo/tv-logos@main/countries';

/// Network id -> logo path (every one checked to load, 2026-10-23).
const _kNetworkLogos = {
  'espn': 'united-states/espn-us.png',
  'tsn': 'canada/tsn-ca.png',
  'sportsnet': 'canada/sportsnet-ca.png',
  'rds': 'canada/rds-ca.png',
  'tva_sports': 'canada/tva-sports-ca.png',
  'fox_sports': 'united-states/fox-sports-us.png',
  'cbs_sports': 'united-states/cbs-sports-network-us.png',
  'tnt_sports': 'argentina/tnt-sports-ar.png',
  'bein': 'united-states/bein-sports-us.png',
  'dazn': 'canada/dazn-ca.png',
  'prima_sport': 'romania/prima-sport-ro.png',
  'canal_sport': 'france/canal-plus-sport-fr.png',
  'willow': 'united-states/willow-us.png',
  'nhl_network': 'united-states/nhl-network-us.png',
  'nba_tv': 'united-states/nba-tv-us.png',
  'nfl_network': 'united-states/nfl-network-us.png',
  'mlb_network': 'united-states/mlb-network-us.png',
  'mls': 'united-states/mls-logo-us.png',
  'golf': 'united-states/nbc-golf-channel-us.png',
  'tennis': 'united-states/tennis-channel-us.png',
  'big_ten': 'united-states/big-ten-network-us.png',
  'sec_network': 'united-states/sec-network-us.png',
  'acc_network': 'united-states/acc-network-us.png',
  'msg': 'united-states/msg-us.png',
  'nesn': 'united-states/nesn-us.png',
  'monumental': 'united-states/monumental-sports-network-us.png',
  'space_city': 'united-states/space-city-home-network-us.png',
};

/// Every sport key [SportsChannelLibrary] tags with.
const kChannelSports = [
  'hockey',
  'basketball',
  'football',
  'soccer',
  'baseball',
  'tennis',
  'golf',
  'racing',
];

/// Most specific first: the first match wins (US "SportsNet LA" before
/// Canada's Sportsnet, regional NBC Sports before NBC Sports, ESPN+ before
/// ESPN).
const kSportsNetworks = <SportsNetwork>[
  // ------------------------------------------------------- league networks
  SportsNetwork('nhl_network', 'NHL Network', SportsNetworkKind.league,
      r'\bNHL ?NETWORK\b',
      sports: {'hockey'}),
  SportsNetwork('nba_tv', 'NBA TV', SportsNetworkKind.league, r'\bNBA ?TV\b',
      sports: {'basketball'}),
  SportsNetwork('nfl_network', 'NFL Network', SportsNetworkKind.league,
      r'\bNFL ?(NETWORK|REDZONE|RED ZONE)\b',
      sports: {'football'}),
  SportsNetwork('mlb_network', 'MLB Network', SportsNetworkKind.league,
      r'\bMLB ?(NETWORK|STRIKE ?ZONE)\b',
      sports: {'baseball'}),
  // Only the channel itself, never an event feed that names the sport
  // ("TSN+ 01: ATP 250 Tennis…" landed in Tennis Channel, owner photo).
  SportsNetwork('mls', 'MLS Season Pass', SportsNetworkKind.league,
      r'\bMLS ?(SEASON PASS|NETWORK)\b',
      sports: {'soccer'}),
  SportsNetwork('golf', 'Golf Channel', SportsNetworkKind.league,
      r'\bGOLF ?(CHANNEL|TV)\b',
      sports: {'golf'}),
  SportsNetwork('tennis_plus', 'Tennis+', SportsNetworkKind.league,
      r'\bTENNIS ?(\+|PLUS)',
      sports: {'tennis'}),
  SportsNetwork('tennis', 'Tennis Channel', SportsNetworkKind.league,
      r'\bTENNIS ?CHANNEL\b',
      sports: {'tennis'}),
  SportsNetwork('big_ten', 'Big Ten Network', SportsNetworkKind.league,
      r'\b(BIG ?TEN|BTN)\b'),
  SportsNetwork('sec_network', 'SEC Network', SportsNetworkKind.league,
      r'\bSEC ?NETWORK\b'),
  SportsNetwork('acc_network', 'ACC Network', SportsNetworkKind.league,
      r'\bACC ?NETWORK\b'),
  // ---------------------------------------------------- regional networks
  SportsNetwork('fanduel', 'FanDuel Sports Network', SportsNetworkKind.regional,
      r'\b(FANDUEL SPORTS|BALLY SPORTS|FDSN)\b'),
  SportsNetwork(
      'nbc_regional',
      'NBC Sports regional',
      SportsNetworkKind.regional,
      r'\bNBC ?SPORTS ?(BAY AREA|CALIFORNIA|CHICAGO|BOSTON|PHILADELPHIA|PHILLY|WASHINGTON|NORTHWEST)\b'),
  SportsNetwork('sportsnet_us', 'SportsNet (US)', SportsNetworkKind.regional,
      r'\b(SPORTSNET (LA|PITTSBURGH|NEW YORK)|SPECTRUM SPORTS ?NET|SNY)\b'),
  SportsNetwork('msg', 'MSG', SportsNetworkKind.regional, r'\bMSG\b'),
  SportsNetwork('nesn', 'NESN', SportsNetworkKind.regional, r'\bNESN\b'),
  SportsNetwork(
      'yes', 'YES Network', SportsNetworkKind.regional, r'\bYES ?NETWORK\b'),
  SportsNetwork(
      'marquee', 'Marquee Sports', SportsNetworkKind.regional, r'\bMARQUEE\b'),
  SportsNetwork('monumental', 'Monumental Sports', SportsNetworkKind.regional,
      r'\bMONUMENTAL\b'),
  SportsNetwork(
      'altitude', 'Altitude', SportsNetworkKind.regional, r'\bALTITUDE\b'),
  SportsNetwork(
      'root', 'Root Sports', SportsNetworkKind.regional, r'\bROOT ?SPORTS\b'),
  SportsNetwork('chsn', 'Chicago Sports Network', SportsNetworkKind.regional,
      r'\b(CHICAGO SPORTS NETWORK|CHSN)\b'),
  SportsNetwork('space_city', 'Space City Home Network',
      SportsNetworkKind.regional, r'\bSPACE CITY\b'),
  // -------------------------------------------------------- sports networks
  SportsNetwork(
      'espn_plus', 'ESPN+', SportsNetworkKind.sports, r'\bESPN ?(\+|PLUS)'),
  SportsNetwork('espn', 'ESPN', SportsNetworkKind.sports, r'\bESPN'),
  SportsNetwork(
      'tsn_plus', 'TSN+', SportsNetworkKind.sports, r'\bTSN ?(\+|PLUS)'),
  SportsNetwork('tsn', 'TSN', SportsNetworkKind.sports, r'\bTSN'),
  SportsNetwork('sportsnet', 'Sportsnet', SportsNetworkKind.sports,
      r'\b(SPORTSNET|SN ?(ONE|1|360|WORLD|EAST|WEST|ONTARIO|PACIFIC))\b'),
  SportsNetwork('rds', 'RDS', SportsNetworkKind.sports, r'\bRDS'),
  SportsNetwork('tva_sports', 'TVA Sports', SportsNetworkKind.sports,
      r'\bTVA ?SPORTS?\b'),
  SportsNetwork('fox_sports', 'Fox Sports', SportsNetworkKind.sports,
      r'\b(FOX ?SPORTS?|FS ?1|FS ?2)\b'),
  SportsNetwork('cbs_sports', 'CBS Sports Network', SportsNetworkKind.sports,
      r'\b(CBS ?SPORTS|CBSSN)\b'),
  SportsNetwork(
      'nbc_sports', 'NBC Sports', SportsNetworkKind.sports, r'\bNBC ?SPORTS\b'),
  SportsNetwork('tnt_sports', 'TNT Sports', SportsNetworkKind.sports,
      r'\b(TNT ?SPORTS?|BT ?SPORT)\b'),
  SportsNetwork('sky_sports', 'Sky Sports', SportsNetworkKind.sports,
      r'\bSKY ?SPORTS?\b'),
  SportsNetwork('bein', 'beIN Sports', SportsNetworkKind.sports, r'\bBEIN\b'),
  SportsNetwork('dazn', 'DAZN', SportsNetworkKind.sports, r'\bDAZN\b'),
  SportsNetwork(
      'eurosport', 'Eurosport', SportsNetworkKind.sports, r'\bEUROSPORT\b'),
  SportsNetwork('supersport', 'SuperSport', SportsNetworkKind.sports,
      r'\bSUPER ?SPORT\b'),
  SportsNetwork('nova_sports', 'Nova Sports', SportsNetworkKind.sports,
      r'\bNOVA ?SPORTS?\b'),
  SportsNetwork('cosmote', 'Cosmote Sport', SportsNetworkKind.sports,
      r'\bCOSMOTE ?SPORT\b'),
  SportsNetwork(
      'digi_sport', 'Digi Sport', SportsNetworkKind.sports, r'\bDIGI ?SPORT\b'),
  SportsNetwork('prima_sport', 'Prima Sport', SportsNetworkKind.sports,
      r'\bPRIMA ?SPORT\b'),
  SportsNetwork('arena_sport', 'Arena Sport', SportsNetworkKind.sports,
      r'\bARENA ?SPORT\b'),
  SportsNetwork(
      'sport_klub', 'Sport Klub', SportsNetworkKind.sports, r'\bSPORT ?KLUB\b'),
  SportsNetwork('canal_sport', 'Canal+ Sport', SportsNetworkKind.sports,
      r'\bCANAL ?\+ ?SPORT'),
  SportsNetwork(
      'viaplay', 'Viaplay Sports', SportsNetworkKind.sports, r'\bVIAPLAY'),
  SportsNetwork('willow', 'Willow', SportsNetworkKind.sports, r'\bWILLOW\b'),
];

/// Word -> candidate networks (in [kSportsNetworks] priority order) for O(1)
/// rejection of non-sports channels. Every [kSportsNetworks] pattern starts on
/// `\b` with one of these words or [_prefixTriggers]; a channel whose words hit
/// none of them skips all ~48 regexes completely.
final Map<String, List<SportsNetwork>> _byWord = () {
  final byId = {for (final n in kSportsNetworks) n.id: n};
  final map = <String, List<SportsNetwork>>{};
  void bind(String id, List<String> words) {
    final net = byId[id];
    if (net == null) return;
    for (final w in words) {
      final list = map[w] ??= [];
      if (!list.contains(net)) list.add(net);
    }
  }

  bind('nhl_network', ['NHL', 'NHLNETWORK']);
  bind('nba_tv', ['NBA', 'NBATV']);
  bind('nfl_network', ['NFL', 'NFLNETWORK', 'NFLREDZONE', 'NFLRED']);
  bind('mlb_network', ['MLB', 'MLBNETWORK', 'MLBSTRIKE', 'MLBSTRIKEZONE']);
  bind('mls', ['MLS', 'MLSSEASON', 'MLSNETWORK']);
  bind('golf', ['GOLF', 'GOLFCHANNEL', 'GOLFTV']);
  bind('tennis_plus', ['TENNIS', 'TENNISPLUS']);
  bind('tennis', ['TENNIS', 'TENNISCHANNEL']);
  bind('big_ten', ['BIG', 'BIGTEN', 'BTN']);
  bind('sec_network', ['SEC', 'SECNETWORK']);
  bind('acc_network', ['ACC', 'ACCNETWORK']);
  bind('fanduel', ['FANDUEL', 'BALLY', 'FDSN']);
  bind('nbc_regional', ['NBC', 'NBCSPORTS']);
  bind('sportsnet_us', ['SPORTSNET', 'SPECTRUM', 'SNY']);
  bind('msg', ['MSG']);
  bind('nesn', ['NESN']);
  bind('yes', ['YES', 'YESNETWORK']);
  bind('marquee', ['MARQUEE']);
  bind('monumental', ['MONUMENTAL']);
  bind('altitude', ['ALTITUDE']);
  bind('root', ['ROOT', 'ROOTSPORTS']);
  bind('chsn', ['CHICAGO', 'CHSN']);
  bind('space_city', ['SPACE']);
  bind('sportsnet', [
    'SPORTSNET',
    'SN',
    'SNONE',
    'SN1',
    'SN360',
    'SNWORLD',
    'SNEAST',
    'SNWEST',
    'SNONTARIO',
    'SNPACIFIC',
  ]);
  bind('tva_sports', ['TVA', 'TVASPORT', 'TVASPORTS']);
  bind('fox_sports', ['FOX', 'FOXSPORT', 'FOXSPORTS', 'FS', 'FS1', 'FS2']);
  bind('cbs_sports', ['CBS', 'CBSSPORTS', 'CBSSN']);
  bind('nbc_sports', ['NBC', 'NBCSPORTS']);
  bind('tnt_sports', ['TNT', 'TNTSPORT', 'TNTSPORTS', 'BT', 'BTSPORT']);
  bind('sky_sports', ['SKY', 'SKYSPORT', 'SKYSPORTS']);
  bind('bein', ['BEIN']);
  bind('dazn', ['DAZN']);
  bind('eurosport', ['EUROSPORT']);
  bind('supersport', ['SUPER', 'SUPERSPORT']);
  bind('nova_sports', ['NOVA', 'NOVASPORT', 'NOVASPORTS']);
  bind('cosmote', ['COSMOTE', 'COSMOTESPORT']);
  bind('digi_sport', ['DIGI', 'DIGISPORT']);
  bind('prima_sport', ['PRIMA', 'PRIMASPORT']);
  bind('arena_sport', ['ARENA', 'ARENASPORT']);
  bind('sport_klub', ['SPORT', 'SPORTKLUB']);
  bind('canal_sport', ['CANAL']);
  bind('willow', ['WILLOW']);
  return map;
}();

final Map<String, List<SportsNetwork>> _byPrefix = () {
  final byId = {for (final n in kSportsNetworks) n.id: n};
  return <String, List<SportsNetwork>>{
    'ESPN': [byId['espn_plus']!, byId['espn']!],
    'TSN': [byId['tsn_plus']!, byId['tsn']!],
    'RDS': [byId['rds']!],
    'VIAPLAY': [byId['viaplay']!],
    'NBCSPORTS': [byId['nbc_regional']!, byId['nbc_sports']!],
    'TENNISPLUS': [byId['tennis_plus']!],
  };
}();

final Map<String, int> _networkOrder = {
  for (var i = 0; i < kSportsNetworks.length; i++) kSportsNetworks[i].id: i,
};

bool _isWordChar(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x30 && c <= 0x39) ||
    c == 0x5F;

/// The network [channel] belongs to, or null. Worked out once per channel
/// object: ~45 patterns over a whole catalogue on every rebuild froze a
/// Fire Stick.
SportsNetwork? sportsNetworkOf(Channel channel) {
  final cached = _networkOf[channel];
  if (cached != null) return cached is SportsNetwork ? cached : null;
  // In capitals before it's cut into words, as the patterns read it: a
  // letter can only become a plain one there (Turkish "beıN" = BEIN).
  final name = channel.sourceName.toUpperCase();
  final len = name.length;
  List<SportsNetwork>? candidates;
  var i = 0;
  while (i < len) {
    while (i < len && !_isWordChar(name.codeUnitAt(i))) {
      i++;
    }
    if (i >= len) break;
    final start = i;
    while (i < len && _isWordChar(name.codeUnitAt(i))) {
      i++;
    }
    final word = name.substring(start, i);
    final exact = _byWord[word];
    if (exact != null) {
      candidates ??= [];
      candidates.addAll(exact);
    }
    if (word.length >= 3) {
      final first = word.codeUnitAt(0);
      if (first == 0x45 && word.startsWith('ESPN')) {
        (candidates ??= []).addAll(_byPrefix['ESPN']!);
      } else if (first == 0x54) {
        if (word.startsWith('TSN')) {
          (candidates ??= []).addAll(_byPrefix['TSN']!);
        } else if (word.startsWith('TENNISPLUS')) {
          (candidates ??= []).addAll(_byPrefix['TENNISPLUS']!);
        }
      } else if (first == 0x52 && word.startsWith('RDS')) {
        (candidates ??= []).addAll(_byPrefix['RDS']!);
      } else if (first == 0x56 && word.startsWith('VIAPLAY')) {
        (candidates ??= []).addAll(_byPrefix['VIAPLAY']!);
      } else if (first == 0x4E && word.startsWith('NBCSPORTS')) {
        (candidates ??= []).addAll(_byPrefix['NBCSPORTS']!);
      }
    }
  }
  if (candidates == null) {
    _networkOf[channel] = _none;
    return null;
  }
  SportsNetwork? found;
  var best = kSportsNetworks.length;
  for (final n in candidates) {
    final rank = _networkOrder[n.id]!;
    if (rank >= best) continue;
    if (n.regex.hasMatch(name)) {
      found = n;
      best = rank;
    }
  }
  _networkOf[channel] = found ?? _none;
  return found;
}

final _networkOf = Expando<Object>('sportsNetwork');
const _none = Object();

/// Order inside a network card: numbered feeds in order (TSN 1 before
/// TSN 2), HD/FHD before 4K before SD at the same number — the first is
/// what OK previews. Keys are worked out once per channel (a sort compares
/// each channel many times).
int compareNetworkChannels(Channel a, Channel b) {
  final ka = _orderKey(a);
  final kb = _orderKey(b);
  final byNumber = ka.$1.compareTo(kb.$1);
  if (byNumber != 0) return byNumber;
  final byBase = ka.$2.compareTo(kb.$2);
  if (byBase != 0) return byBase;
  return ka.$3.compareTo(kb.$3);
}

final _orderKeys = Expando<(int, String, int)>('sportsOrder');
final _qualityWords = RegExp(r'\b(FHD|UHD|HD|SD|4K|1080P?|2160P?|HEVC)\b');
final _orderSpaces = RegExp(r'\s+');
final _firstNumber = RegExp(r'(\d+)');
final _fhd = RegExp(r'\b(FHD|1080)');
final _hd = RegExp(r'\bHD\b');
final _uhd = RegExp(r'\b(4K|UHD|2160)');
final _sd = RegExp(r'\bSD\b');

(int, String, int) _orderKey(Channel c) => _orderKeys[c] ??= () {
      final n = c.sourceName.toUpperCase();
      final base =
          n.replaceAll(_qualityWords, '').replaceAll(_orderSpaces, ' ').trim();
      final number =
          int.tryParse(_firstNumber.firstMatch(base)?.group(1) ?? '') ?? 0;
      final quality = _fhd.hasMatch(n)
          ? 0
          : _hd.hasMatch(n)
              ? 1
              : _uhd.hasMatch(n)
                  ? 2
                  : _sd.hasMatch(n)
                      ? 4
                      : 3;
      return (number, base, quality);
    }();
