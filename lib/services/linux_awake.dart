// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

/// Linux: asks the desktop not to turn the screen off, or not to go to sleep,
/// through its Inhibit portal (also from inside a Flatpak, no permission
/// needed). Each has a request of its own, beside the player's (WakelockPlus,
/// which has one switch for the whole app). Windows: DesktopTray's runner
/// calls.
class LinuxAwake {
  LinuxAwake._(this._what, this._flags, this._reason);

  /// A phone's Vesper Remote is connected: the screen stays on.
  static final screen =
      LinuxAwake._('the screen stays on', 8, 'A phone is the remote control');

  /// An iPhone / Apple TV plays from the V-Musik server: no sleep, the screen
  /// may still turn off.
  static final sleep = LinuxAwake._(
      'the computer stays awake', 4, 'Playing music to another device');

  static bool get supported =>
      debugCall != null || (!kIsWeb && Platform.isLinux);

  /// Tests: instead of the desktop: the flags asked for = its handle, null =
  /// let go of [handle].
  @visibleForTesting
  static Future<String?> Function(int? flags, String? handle)? debugCall;

  static const _name = 'org.freedesktop.portal.Desktop';

  final String _what;

  /// The portal's: 4 = suspend, 8 = idle.
  final int _flags;
  final String _reason;
  String? _handle;
  bool _want = false;
  Future<void> _turn = Future.value();
  static DBusClient? _bus;

  Future<void> hold(bool on) {
    _want = on;
    return _turn = _turn.then((_) => _apply());
  }

  Future<void> _apply() async {
    final handle = _handle;
    if (_want == (handle != null)) return;
    try {
      if (_want) {
        _handle = await _call(_flags, null);
      } else {
        _handle = null;
        await _call(null, handle);
      }
      debugPrint('LinuxAwake: $_what${_want ? '' : ' no longer'}');
    } catch (e) {
      debugPrint('LinuxAwake: $_what: refused (${e.runtimeType})');
    }
  }

  Future<String?> _call(int? flags, String? handle) async {
    final fake = debugCall;
    if (fake != null) return fake(flags, handle);
    final bus = _bus ??= DBusClient.session();
    const wait = Duration(seconds: 5);
    if (flags == null) {
      await DBusRemoteObject(bus, name: _name, path: DBusObjectPath(handle!))
          .callMethod('org.freedesktop.portal.Request', 'Close', [],
              replySignature: DBusSignature.empty)
          .timeout(wait);
      return null;
    }
    final reply = await DBusRemoteObject(bus,
            name: _name,
            path: DBusObjectPath('/org/freedesktop/portal/desktop'))
        .callMethod(
            'org.freedesktop.portal.Inhibit',
            'Inhibit',
            [
              const DBusString(''),
              DBusUint32(flags),
              DBusDict.stringVariant({'reason': DBusString(_reason)}),
            ],
            replySignature: DBusSignature('o'))
        .timeout(wait);
    return reply.returnValues.single.asObjectPath().value;
  }
}
