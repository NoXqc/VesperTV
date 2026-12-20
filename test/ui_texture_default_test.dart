import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/device_defaults.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// GitHub #59 (LOG-T7WKPG): the Google TV Streamer's PowerVR driver crashed
/// in glDrawArrays while the menus were drawn on a TextureView. Its default
/// for Draw the menus inside the app window is off (MainActivity's rule);
/// every other box keeps it on, and a switch the user set always wins.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const streamer = DeviceFingerprint(
      manufacturer: 'Google',
      model: 'Google TV Streamer',
      hardware: 'mt8696',
      socModel: 'MT8696',
      sdk: '34');
  const homatics = DeviceFingerprint(
      manufacturer: 'Homatics', model: 'Box R 4K Plus', sdk: '30');
  const fireStick =
      DeviceFingerprint(manufacturer: 'Amazon', model: 'AFTKM', sdk: '28');

  tearDown(() => DeviceDefaults.fingerprint = const DeviceFingerprint());

  test('off by default on the Google TV Streamer only', () {
    expect(DeviceDefaults.uiTextureByDefault(streamer), isFalse);
    expect(
        DeviceDefaults.uiTextureByDefault(
            const DeviceFingerprint(model: ' google tv streamer ')),
        isFalse);
    expect(DeviceDefaults.uiTextureByDefault(homatics), isTrue);
    expect(DeviceDefaults.uiTextureByDefault(fireStick), isTrue);
    // Not read yet / not Android: the old default.
    expect(
        DeviceDefaults.uiTextureByDefault(const DeviceFingerprint()), isTrue);
  });

  test('the Settings switch shows the same default, the user\'s choice wins',
      () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init(migrate: false);

    DeviceDefaults.fingerprint = homatics;
    expect(storage.getUiTexture(), isTrue);

    DeviceDefaults.fingerprint = streamer;
    expect(storage.getUiTexture(), isFalse);

    await storage.setUiTexture(true);
    expect(storage.getUiTexture(), isTrue);

    SharedPreferences.setMockInitialValues({AppConstants.keyUiTexture: false});
    final other = StorageService();
    await other.init(migrate: false);
    DeviceDefaults.fingerprint = homatics;
    expect(other.getUiTexture(), isFalse);
  });
}
