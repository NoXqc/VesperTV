import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/home_wallpaper.dart';
import '../../services/phone_pairing_service.dart';
import '../../services/storage_service.dart';
import '../../services/viewer_profile_service.dart';
import '../../utils/home_page_look.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/ink_layer.dart';
import '../../widgets/profile_photo_actions.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_dialog_option.dart';
import '../../widgets/tv_switch_list_tile.dart';

/// Settings > General > Home wallpaper: the viewer's own picture behind
/// Home (see [HomeWallpaper]). A preview of the current one, then the
/// profile-photo buttons: from the phone (QR, Wi-Fi), Choose a photo on a
/// computer / phone, Remove. With a picture set, a switch also shows it
/// behind Who's watching while this viewer's card is highlighted (owner,
/// 2026-11-10). Several pictures since 2026-12-29: a new one is first (the
/// wallpaper everywhere); a switch lets them all take turns behind Home
/// (`HomeBackground.wallpapers`).
class HomeWallpaperScreen extends StatefulWidget {
  const HomeWallpaperScreen({super.key});

  @override
  State<HomeWallpaperScreen> createState() => _HomeWallpaperScreenState();
}

class _HomeWallpaperScreenState extends State<HomeWallpaperScreen> {
  /// The first one is the wallpaper. With its date: a file keeps its name when
  /// another picture takes its place.
  List<(File, int)> _pictures = const [];
  final _first = FocusNode(debugLabel: 'wallpaper first');
  late final String _viewer = context.read<ViewerProfileService>().active.id;
  late final StorageService _storage = context.read<StorageService>();
  late bool _onProfiles = _storage.getWallpaperOnProfiles();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final pictures = [
      for (final f in await HomeWallpaper.instance.files(_viewer))
        (f, (await f.lastModified()).millisecondsSinceEpoch),
    ];
    if (mounted) setState(() => _pictures = pictures);
  }

  Future<void> _menu(File picture, bool first) async {
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        title: Text(tr('Home wallpaper')),
        children: [
          if (!first)
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop('first'),
              child: Text(tr('Use as my wallpaper')),
            ),
          TvDialogOption(
            autofocus: first,
            onPressed: () => Navigator.of(context).pop('remove'),
            child: Text(tr('Remove')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (choice == 'first') {
      await HomeWallpaper.instance.putFirst(_viewer, picture);
    } else if (choice == 'remove') {
      await HomeWallpaper.instance.removeOne(_viewer, picture);
    } else {
      return;
    }
    await _refresh();
    // The picture under the remote is another one now, or gone.
    if (mounted) _first.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences>();
    final messenger = ScaffoldMessenger.of(context);
    return SettingsScaffold(
      title: tr('Home wallpaper'),
      body: ListView(
          // Sized to its rows: a floating panel hugs them.
          shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          Text(tr(
              'Shows behind Home when the card you are on has no picture of its own, instead of the live channels\' colours.')),
          const SizedBox(height: 16),
          if (_pictures.isNotEmpty) ...[
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final (i, (file, date)) in _pictures.indexed)
                _Picture(
                    key: ValueKey('wallpaper-$i'),
                    file: file,
                    date: date,
                    first: i == 0,
                    alone: _pictures.length == 1,
                    onTap: () => _menu(file, i == 0)),
            ]),
            const SizedBox(height: 8),
            Text(
                _pictures.length == 1
                    ? tr('On: your picture shows behind Home.')
                    : tr('OK on a picture to use it or remove it. {n} at most.',
                        {'n': '${HomeWallpaper.most}'}),
                style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 16),
          ],
          ProfilePhotoActions(
            kind: PairingKind.wallpaper,
            autofocus: true,
            firstFocusNode: _first,
            maxBytes: HomeWallpaper.maxBytes,
            errorText: tr(
                'Could not read the picture. Choose a JPEG or PNG under 15 MB.'),
            hasPhoto: false,
            onPhoto: (bytes) async {
              if (!await HomeWallpaper.instance.addFirst(_viewer, bytes)) {
                messenger.showSnackBar(SnackBar(
                    content: Text(tr(
                        'You have {n} pictures, the most there can be. Remove one first.',
                        {'n': '${HomeWallpaper.most}'}))));
              } else if (prefs.homeBackground == HomeBackground.theme) {
                // "Only the theme" would hide the picture just added.
                prefs.setHomeBackground(HomeBackground.focus);
              }
              await _refresh();
            },
            onRemove: () {},
          ),
          // One after the other: the same choice as Home background.
          if (_pictures.length > 1) ...[
            const SizedBox(height: 16),
            TvSwitchListTile(
              title: Text(tr('Show them one after the other')),
              subtitle: Text(tr(
                  'Behind Home, a new one every 25 seconds. The same as Home background > My wallpapers.')),
              value: prefs.homeBackground == HomeBackground.wallpapers,
              onChanged: (on) => prefs.setHomeBackground(
                  on ? HomeBackground.wallpapers : HomeBackground.focus),
            ),
          ],
          if (_pictures.isNotEmpty) ...[
            const SizedBox(height: 16),
            TvSwitchListTile(
              title: Text(tr('Also behind "Who is watching?"')),
              subtitle: Text(tr(
                  'Shows while your profile is highlighted. Needs Launch with profiles selector (Settings > Profiles & startup).')),
              value: _onProfiles,
              onChanged: (value) {
                setState(() => _onProfiles = value);
                _storage.setWallpaperOnProfiles(value);
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// One of the viewer's pictures: OK = use it, remove it.
class _Picture extends StatefulWidget {
  const _Picture(
      {super.key,
      required this.file,
      required this.date,
      required this.first,
      required this.alone,
      required this.onTap});
  final File file;
  final int date;
  final bool first, alone;
  final VoidCallback onTap;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  bool _focused = false;
  // By its bytes: the file's name stays when its picture changes.
  late Future<Uint8List> _bytes = widget.file.readAsBytes();

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    if (old.file.path != widget.file.path || old.date != widget.date) {
      _bytes = widget.file.readAsBytes();
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final width = widget.alone ? 320.0 : 176.0;
    return InkLayer(
      child: Semantics(
        button: true,
        label: tr('Home wallpaper'),
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (f) => setState(() => _focused = f),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: width,
            height: width * 9 / 16,
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: _focused ? accent : Colors.white24,
                  width: _focused ? 3 : 1),
            ),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(10)),
            child: Stack(fit: StackFit.expand, children: [
              FutureBuilder(
                future: _bytes,
                builder: (_, bytes) => bytes.hasData
                    ? Image.memory(bytes.data!,
                        fit: BoxFit.cover,
                        cacheWidth: (width * 2).round(),
                        errorBuilder: (_, __, ___) => const SizedBox.shrink())
                    : const SizedBox.shrink(),
              ),
              if (widget.first && !widget.alone)
                Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(Icons.check_circle, color: accent, size: 20),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
