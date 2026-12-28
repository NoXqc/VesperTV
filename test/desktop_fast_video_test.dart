import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/desktop_stream_setup.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Playback > Fast video drawing (Windows).
void main() {
  test('off until chosen, saved, and never synced to another device', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    expect(desktopFastVideo, isFalse);
    expect(storage.getDesktopFastVideo(), isFalse);
    await storage.setDesktopFastVideo(true);
    expect(storage.getDesktopFastVideo(), isTrue);
    expect(storage.exportForSync(),
        isNot(contains(AppConstants.keyDesktopFastVideo)));
  });
}
