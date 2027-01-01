import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../utils/app_store.dart';
import '../utils/constants.dart';
import 'device_defaults.dart';
import 'phone_pairing_service.dart' show kPairRelayBase, kRelayAppHeaders;

enum SupporterKind {
  /// The Discord's moderators (owner, 2026-12-30: "some of the most
  /// important people").
  moderator,
  founder,
  supporter;

  static SupporterKind? of(Object? id) =>
      values.where((k) => k.name == id).firstOrNull;

  String get label => switch (this) {
        moderator => tr('Moderator'),
        founder => tr('Founder'),
        supporter => tr('Supporter'),
      };
}

/// One line of the chat with the developer.
class LoungeMessage {
  const LoungeMessage(
      {required this.n,
      required this.mine,
      required this.text,
      required this.at});

  final int n;
  final bool mine;
  final String text;
  final DateTime at;

  static LoungeMessage? fromJson(Object? json) {
    if (json is! Map) return null;
    final n = json['n'], text = json['text'], at = json['at'];
    if (n is! int || text is! String || at is! num) return null;
    return LoungeMessage(
        n: n,
        mine: json['from'] == 'me',
        text: text,
        at: DateTime.fromMillisecondsSinceEpoch(at.toInt() * 1000));
  }
}

/// The names whose owners said yes to the wall.
class LoungeWall {
  const LoungeWall(this.founders, this.supporters,
      {this.moderators = const []});

  final List<String> moderators;
  final List<String> founders;
  final List<String> supporters;

  bool get isEmpty =>
      moderators.isEmpty && founders.isEmpty && supporters.isEmpty;
}

/// Why the lounge said no.
enum LoungeProblem {
  code,
  off,
  devices,
  tooMany,
  offline;

  String get text => switch (this) {
        code => tr("That code isn't right. Check it and try again."),
        off => tr(
            'This code was turned off. Write to NoX on Discord for a new one.'),
        devices => tr(
            'This code is already used on 8 devices. Write to NoX on Discord.'),
        tooMany => tr('Too many tries for now. Try again later.'),
        offline => tr(
            "Couldn't reach the VesperTV server. Check the internet connection and try again."),
      };
}

class _Refused implements Exception {
  const _Refused(this.problem);
  final LoungeProblem problem;
}

/// The Supporters' lounge (owner, 2026-12-30; dev-notes/supporters-lounge.md):
/// a thank-you for the people who help pay for VesperTV. A personal code the
/// owner makes on Discord opens it: a Founder / Supporter tag beside the
/// app's name, a thank-you on the splash, a chat with the developer and a
/// name on the wall. No feature of the app is behind it.
///
/// Never in an App Store build ([available]): Apple doesn't let a code
/// unlock anything there.
class SupportersLounge extends ChangeNotifier {
  SupportersLounge._();
  static final instance = SupportersLounge._();

  static bool get available => !appStoreBuild;

  /// The page for a phone's browser: `#<code>` after it signs in there (the
  /// part after the # never reaches the server).
  static const pageUrl = '$kPairRelayBase/lounge';

  static const maxText = 1500;

  /// How often a new answer is looked for while VesperTV is open.
  static const lookEvery = Duration(hours: 3);

  @visibleForTesting
  static http.Client? debugClient;

  SharedPreferences? _prefs;
  String? _code;
  SupporterKind? _kind;
  String _name = '';
  String _since = '';
  bool _tag = true;
  int _read = 0;

  bool _wall = false;
  int _last = 0;
  final List<LoungeMessage> _messages = [];
  LoungeProblem? _problem;
  DateTime? _lookedAt;
  int _announced = 0;
  Future<LoungeProblem?>? _looking;
  AppLifecycleListener? _lifecycle;
  bool _reading = false;

  bool get unlocked => available && _kind != null;
  SupporterKind? get kind => available ? _kind : null;
  String get name => _name;
  String? get code => _code == null ? null : shown(_code!);
  bool get onWall => _wall;

  /// Settled by the supporter: the tag beside the app's name.
  bool get showTag => _tag;

  List<LoungeMessage> get messages => List.unmodifiable(_messages);
  LoungeProblem? get problem => _problem;

  /// The month they came in ("2026-12"); null when it isn't known.
  DateTime? get since {
    final p = _since.split('-');
    final y = int.tryParse(p.first),
        m = p.length > 1 ? int.tryParse(p[1]) : null;
    return y == null || m == null ? null : DateTime(y, m);
  }

  /// Answers not read yet.
  int get unread =>
      unlocked ? _messages.where((m) => !m.mine && m.n > _read).length : 0;

  /// What counts of a typed code: `vesper-7k2q m4xd` is `7K2QM4XD`.
  static String plain(String typed) {
    final text = typed.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    return text.length == 14 && text.startsWith('VESPER')
        ? text.substring(6)
        : text;
  }

  static String shown(String code) => code.length == 8
      ? 'VESPER-${code.substring(0, 4)}-${code.substring(4)}'
      : code;

  /// Reads what this device knows. Called in main() for the splash, and
  /// again once a sync's held settings are in.
  void load(SharedPreferences prefs) {
    _prefs = prefs;
    Map<String, dynamic> json = const {};
    try {
      final saved = prefs.getString(AppConstants.keySupporter);
      if (saved != null) json = jsonDecode(saved) as Map<String, dynamic>;
    } catch (_) {
      // Damaged: locked, the code can be typed again.
    }
    final code = json['code'];
    final before = _code;
    _code = code is String && code.isNotEmpty ? code : null;
    _kind = _code == null ? null : SupporterKind.of(json['kind']);
    _name = '${json['name'] ?? ''}';
    _since = '${json['since'] ?? ''}';
    _tag = json['tag'] != false;
    _read = json['read'] is int ? json['read'] as int : 0;
    if (before != _code) _forgetChat();
    notifyListeners();
  }

  void _forgetChat() {
    _messages.clear();
    _last = 0;
    _wall = false;
    _problem = null;
    _lookedAt = null;
    _announced = 0;
  }

  Future<void> _save() async {
    final prefs = _prefs;
    if (prefs == null) return;
    if (_code == null) {
      await prefs.remove(AppConstants.keySupporter);
      return;
    }
    final json = jsonEncode({
      'code': _code,
      'kind': _kind?.name,
      'name': _name,
      'since': _since,
      if (!_tag) 'tag': false,
      'read': _read,
    });
    if (json != prefs.getString(AppConstants.keySupporter)) {
      await prefs.setString(AppConstants.keySupporter, json);
    }
  }

  /// This install's own place on the code; never carried to another device.
  String _device() {
    final prefs = _prefs!;
    var id = prefs.getString(AppConstants.keyLoungeDevice);
    if (id == null || id.length < 16) {
      final r = Random.secure();
      id =
          'app-${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      unawaited(prefs.setString(AppConstants.keyLoungeDevice, id));
    }
    return id;
  }

  Future<Map<String, dynamic>> _ask(String method, String path,
      {String? code, Map<String, Object?>? body}) async {
    final http.Response res;
    try {
      final request = http.Request(method, Uri.parse('$kPairRelayBase$path'));
      request.headers.addAll({
        ...kRelayAppHeaders,
        'X-Lounge-Code': code ?? _code ?? '',
        'X-Lounge-Device': _device(),
      });
      if (body != null) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.bodyBytes = utf8.encode(jsonEncode(body));
      }
      final client = debugClient ?? http.Client();
      try {
        res = await http.Response.fromStream(
                await client.send(request).timeout(const Duration(seconds: 15)))
            .timeout(const Duration(seconds: 15));
      } finally {
        if (debugClient == null) client.close();
      }
    } catch (_) {
      throw const _Refused(LoungeProblem.offline);
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.bodyBytes.isEmpty) return const {};
      try {
        return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      } catch (_) {
        throw const _Refused(LoungeProblem.offline);
      }
    }
    // Only the lounge's own words lock or refuse anything: a proxy's error
    // page or a server without the lounge is "not reached".
    throw _Refused(switch (res.headers['x-lounge-error']) {
      'code' => LoungeProblem.code,
      'off' => LoungeProblem.off,
      'devices' => LoungeProblem.devices,
      'too-many' => LoungeProblem.tooMany,
      _ when res.statusCode == 429 => LoungeProblem.tooMany,
      _ => LoungeProblem.offline,
    });
  }

  void _take(Map<String, dynamic> json) {
    _kind = SupporterKind.of(json['kind']) ?? _kind ?? SupporterKind.supporter;
    _name = '${json['name'] ?? _name}';
    _since = '${json['since'] ?? _since}';
    _wall = json['wall'] == true;
    for (final m in json['messages'] as List? ?? const []) {
      final message = LoungeMessage.fromJson(m);
      if (message == null || _messages.any((x) => x.n == message.n)) continue;
      _messages.add(message);
    }
    _messages.sort((a, b) => a.n.compareTo(b.n));
    final last = json['last'];
    if (last is int && last > _last) _last = last;
    _problem = null;
    _lookedAt = DateTime.now();
  }

  /// Types a code in: null = open, else why not.
  Future<LoungeProblem?> unlock(String typed) async {
    final code = plain(typed);
    if (code.length != 8) return LoungeProblem.code;
    try {
      final json = await _ask('GET', '/api/lounge?after=0', code: code);
      _forgetChat();
      _code = code;
      _take(json);
      _read = _last;
      await _save();
      debugPrint('Lounge: unlocked (${_kind!.name})');
      notifyListeners();
      return null;
    } on _Refused catch (e) {
      debugPrint('Lounge: code refused (${e.problem.name})');
      return e.problem;
    }
  }

  /// Looks for answers and for a changed name or kind. A code that was
  /// turned off locks the lounge again; nothing else does (no internet, a
  /// server that has a problem).
  Future<LoungeProblem?> look() => _looking ??= _look().whenComplete(() {
        _looking = null;
      });

  Future<LoungeProblem?> _look() async {
    final code = _code;
    if (!available || code == null) return null;
    try {
      final json = await _ask('GET', '/api/lounge?after=$_last');
      if (code != _code) return null;
      _take(json);
      if (_reading) _read = _last;
      await _save();
      notifyListeners();
      return null;
    } on _Refused catch (e) {
      if (code != _code) return null;
      if (e.problem == LoungeProblem.off) {
        debugPrint('Lounge: the code was turned off');
        await lock();
        _problem = LoungeProblem.off;
      } else {
        _problem = e.problem;
      }
      notifyListeners();
      return e.problem;
    }
  }

  /// Sends [text]; null = it's on its way.
  Future<LoungeProblem?> say(String text) async {
    try {
      final info = await PackageInfo.fromPlatform();
      await _ask('POST', '/api/lounge/say', body: {
        'text': text.trim(),
        'app': [
          'VesperTV ${info.version}+${info.buildNumber}',
          _deviceName(),
        ].where((s) => s.isNotEmpty).join(' · '),
      });
    } on _Refused catch (e) {
      return e.problem;
    }
    await look();
    return null;
  }

  static String _deviceName() {
    final d = DeviceDefaults.fingerprint;
    final name = '${d.manufacturer} ${d.model}'.trim();
    return name.isEmpty ? Platform.operatingSystem : name;
  }

  Future<LoungeProblem?> setOnWall(bool value) async {
    final before = _wall;
    _wall = value;
    notifyListeners();
    try {
      await _ask('POST', '/api/lounge/wall', body: {'show': value});
      return null;
    } on _Refused catch (e) {
      _wall = before;
      notifyListeners();
      return e.problem;
    }
  }

  Future<void> setShowTag(bool value) async {
    _tag = value;
    notifyListeners();
    await _save();
  }

  /// The chat is on screen: what comes in is read.
  set reading(bool value) {
    _reading = value;
    if (!value || _read == _last) return;
    _read = _last;
    unawaited(_save());
    // From a build or dispose too: later than this frame.
    scheduleMicrotask(notifyListeners);
  }

  /// Takes the code off this device (and, with sync, the others).
  Future<void> lock() async {
    _code = null;
    _kind = null;
    _name = _since = '';
    _tag = true;
    _read = 0;
    _forgetChat();
    await _save();
    notifyListeners();
  }

  static LoungeWall? _lastWall;
  static DateTime? _wallReadAt;

  /// The wall as it was last read: shown at once while it is read again.
  static LoungeWall? get lastWall => _lastWall;

  /// The wall is on the first page of Settings' first row: not a request each
  /// time the remote passes there.
  static bool get wallFresh =>
      _lastWall != null &&
      DateTime.now().difference(_wallReadAt!) < const Duration(minutes: 10);

  /// The wall; null when the server can't be reached.
  static Future<LoungeWall?> wall() async {
    final client = debugClient ?? http.Client();
    try {
      final res = await client
          .get(Uri.parse('$kPairRelayBase/api/lounge/wall'),
              headers: kRelayAppHeaders)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map;
      List<String> names(String key) => [
            for (final p in json[key] as List? ?? const [])
              if (p is Map && p['name'] is String) p['name'] as String
          ];
      _wallReadAt = DateTime.now();
      return _lastWall = LoungeWall(names('founders'), names('supporters'),
          moderators: names('moderators'));
    } catch (_) {
      return null;
    } finally {
      if (debugClient == null) client.close();
    }
  }

  /// Looks once after the launch and then when VesperTV comes back to the
  /// screen or stays open, [lookEvery] apart. [onAnswer] = a new answer came
  /// in while its page wasn't open. A device without a code never asks.
  void begin({required VoidCallback onAnswer}) {
    if (!available) return;
    Future<void> due() async {
      final at = _lookedAt;
      if (_code == null ||
          (at != null && DateTime.now().difference(at) < lookEvery)) {
        return;
      }
      await look();
      final newest = _messages.where((m) => !m.mine).lastOrNull?.n ?? 0;
      if (unread > 0 && !_reading && newest > _announced) {
        _announced = newest;
        onAnswer();
      }
    }

    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(due()));
    Timer.periodic(lookEvery, (_) {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
        unawaited(due());
      }
    });
    unawaited(due());
  }

  @visibleForTesting
  void debugReset() {
    _prefs = null;
    _code = null;
    _kind = null;
    _name = _since = '';
    _tag = true;
    _read = 0;
    _reading = false;
    _lastWall = null;
    _wallReadAt = null;
    _forgetChat();
  }
}
