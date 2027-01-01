import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../../services/app_update_service.dart';
import '../../services/storage_service.dart';
import '../../services/update_reminder.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/settings_scaffold.dart';
import '../../l10n/l10n.dart';
import 'release_notes_screen.dart';
import 'settings_places.dart' show swallowHeldOk;

/// Settings > Check for Updates — the in-app replacement for a Play Store
/// auto-update, since this is a sideloaded app with no store distribution.
/// See AppUpdateService's doc comment for the full check/download/install
/// mechanism and its one hard limit: Android itself, not this app, decides
/// whether the actual install step needs a fresh user tap on its own
/// confirmation dialog — nothing past handing the APK to the installer can
/// be automated further.
///
/// Update channel (2026-11-21): Stable = the weekly release, Test builds =
/// GitHub pre-releases too ([UpdateChannel]); this device only.
///
/// Whether a window or a gold dot says that an update is out is a row in
/// Settings, under this page's ([UpdateReminder]).
class CheckUpdatesScreen extends StatefulWidget {
  const CheckUpdatesScreen({super.key, this.startWith, this.updateService});

  final AppUpdateService? updateService;

  /// From the launch update popup's "Update": skip the check and start
  /// the download (Android) / open the download page (Windows) at once.
  final UpdateInfo? startWith;

  @override
  State<CheckUpdatesScreen> createState() => _CheckUpdatesScreenState();
}

enum _Status {
  idle,
  checking,
  upToDate,
  updateAvailable,
  downloading,
  readyToInstall,
  error
}

class _CheckUpdatesScreenState extends State<CheckUpdatesScreen> {
  late final _updateService = widget.updateService ?? AppUpdateService();
  String _currentVersion = '';
  _Status _status = _Status.idle;
  UpdateInfo? _update;
  double _downloadProgress = 0;
  String? _errorMessage;
  String? _downloadedApkPath;
  late UpdateChannel _channel;

  /// The version the last Install handed to Android that never arrived
  /// (GitHub #22), shown under the current version.
  String? _lastFailure;

  @override
  void initState() {
    super.initState();
    // Optional: a screen built without the app around it (tests) is Stable.
    _channel = UpdateChannel.parse(
        context.read<StorageService?>()?.getUpdateChannel());
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _currentVersion = info.version);
    });
    _updateService.lastInstallFailure().then((version) {
      if (mounted && version != null) setState(() => _lastFailure = version);
    });
    final start = widget.startWith;
    if (start != null) {
      _update = start;
      _status = _Status.updateAvailable;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _updateService.downloadInBrowser ? _openWindowsDownload() : _download();
      });
    } else if (WaitingUpdate.value case final waiting?) {
      // Quiet: what the gold dot is about, without another check.
      _update = waiting;
      _status = _Status.updateAvailable;
    }
  }

  Future<void> _check() async {
    setState(() {
      _status = _Status.checking;
      _errorMessage = null;
    });
    try {
      final update = await _updateService.checkForUpdate(channel: _channel);
      if (!mounted) return;
      WaitingUpdate.note(context.read<StorageService?>(), update);
      setState(() {
        _update = update;
        _status = update == null ? _Status.upToDate : _Status.updateAvailable;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _Status.error;
        _errorMessage = e.toString();
      });
    }
  }

  /// Windows' entire update flow — see AppUpdateService.openInBrowser's
  /// doc comment for why there's no download/install state machine to
  /// drive here the way Android's [_download]/[_install] do: nothing past
  /// opening the browser can be automated on this platform at all yet.
  Future<void> _openWindowsDownload() async {
    final update = _update;
    if (update == null) return;
    final opened = await _updateService.openInBrowser(update.downloadUrl);
    if (!mounted || opened) return;
    setState(() {
      _status = _Status.error;
      _errorMessage = tr('Couldn\'t open the download link.');
    });
  }

  Future<void> _download() async {
    final update = _update;
    if (update == null || _status == _Status.downloading) return;
    setState(() {
      _status = _Status.downloading;
      _downloadProgress = 0;
      _downloadedApkPath = null;
    });
    try {
      final file = await _updateService.downloadUpdate(
        update.downloadUrl,
        expectedSizeBytes: update.apkSizeBytes,
        onProgress: (fraction) {
          if (mounted) setState(() => _downloadProgress = fraction);
        },
      );
      debugPrint('AppUpdate: downloaded ${update.version} '
          '(${update.apkSizeBytes ~/ (1024 * 1024)} MB)');
      if (!mounted) return;
      setState(() {
        _downloadedApkPath = file.path;
        _status = _Status.readyToInstall;
      });
    } catch (e) {
      debugPrint('AppUpdate: download of ${update.version} failed: $e');
      if (!mounted) return;
      setState(() {
        _status = _Status.error;
        _errorMessage = e.toString();
      });
    }
  }

  /// The other channel picked: saved, then checked at once (a download in
  /// progress keeps going).
  Future<void> _setChannel(UpdateChannel channel) async {
    if (channel == _channel) return;
    setState(() => _channel = channel);
    await context.read<StorageService?>()?.setUpdateChannel(channel.name);
    if (!mounted) return;
    if (_status != _Status.downloading && _status != _Status.readyToInstall) {
      await _check();
    }
  }

  Future<void> _install() async {
    final path = _downloadedApkPath;
    if (path == null) return;
    final canInstall = await _updateService.canRequestInstalls();
    if (!canInstall) {
      if (!mounted) return;
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Allow installing updates')),
          content: Text(
            tr('Android needs one-time permission for VesperTV to install an update it downloaded. The next screen is Android\'s own settings — turn the toggle on, then come back here and press Install again.'),
          ),
          // Plain TextButton/FilledButton left which one has D-pad focus
          // ambiguous — FilledButton's permanent solid fill looks the
          // same whether it's actually focused or not. ModeButton is this
          // app's established fix elsewhere for exactly this.
          actions: [
            ModeButton(
              label: tr('Cancel'),
              selected: false,
              onTap: () => Navigator.of(context).pop(false),
            ),
            ModeButton(
              label: tr('Open Settings'),
              selected: false,
              onTap: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      );
      if (proceed == true) await _updateService.requestInstallPermission();
      return;
    }
    debugPrint("AppUpdate: handing ${_update?.version} to Android's installer");
    await _updateService.installApk(path);
  }

  @override
  Widget build(BuildContext context) {
    return withTvThemeIfNeeded(
        context,
        (context) => SettingsScaffold(
              title: tr('Check for Updates'),
              body: ListView(
                // Sized to its rows: a floating panel hugs them.
                shrinkWrap: true,
                padding: const EdgeInsets.all(16),
                children: [
                  // The version here and the one out, on one line (two on a
                  // phone).
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 4,
                    children: [
                      Text(
                        _currentVersion.isEmpty
                            ? tr('Current version: —')
                            : tr('Current version: {currentVersion}',
                                {'currentVersion': _currentVersion}),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (_news case final news?)
                        Text(news,
                            style: Theme.of(context).textTheme.titleSmall),
                    ],
                  ),
                  if (_lastFailure != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      tr("The update to {version} didn't install: this device still has the version above. Try again; if it fails again, free some storage or install it with the Downloader app.",
                          {'version': _lastFailure!}),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 12),
                  ..._buildActions(context),
                  const SizedBox(height: 20),
                  ..._buildChannel(context),
                ],
              ),
            ));
  }

  /// What the check says, beside the current version.
  String? get _news => switch (_status) {
        _Status.upToDate => tr('You\'re on the latest version.'),
        _Status.readyToInstall => tr('Download complete.'),
        _Status.updateAvailable || _Status.downloading => _update!.testBuild
            ? tr('Test build {version} is available',
                {'version': _update!.version})
            : tr('Version {version} is available',
                {'version': _update!.version}),
        _Status.idle || _Status.checking || _Status.error => null,
      };

  /// The step's button, and the version's notes beside it. One window, no
  /// scrolling, whatever the step (owner, 2026-12-31): the notes were a box
  /// under the button and pushed the choices below the edge. The button stays
  /// the same one through the steps, so the remote stays on it.
  List<Widget> _buildActions(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final browser = _updateService.downloadInBrowser;
    final (IconData icon, String label, VoidCallback onTap) = switch (_status) {
      _Status.idle => (
          Icons.system_update,
          tr('Check for Updates'),
          _check
        ),
      _Status.checking => (Icons.hourglass_top, tr('Checking...'), () {}),
      _Status.upToDate => (Icons.refresh, tr('Check Again'), _check),
      _Status.updateAvailable when browser => (
          Icons.open_in_browser,
          tr('Open Download Page'),
          _openWindowsDownload
        ),
      _Status.updateAvailable => (
          Icons.download,
          tr('Download & Install'),
          _download
        ),
      _Status.downloading => (
          Icons.download,
          tr('Downloading update... {p}%',
              {'p': (_downloadProgress * 100).toStringAsFixed(0)}),
          () {}
        ),
      _Status.readyToInstall => (
          Icons.install_mobile,
          tr('Install'),
          _install
        ),
      _Status.error => (Icons.refresh, tr('Try Again'), _check),
    };
    final notes = _status == _Status.error || _status == _Status.checking
        ? null
        : _update;
    final note = switch (_status) {
      _Status.updateAvailable when browser => switch (defaultTargetPlatform) {
          // macOS gets the release's .dmg (since 1.0.73), Windows a zip,
          // Linux the Flatpak or the tarball.
          TargetPlatform.macOS => tr(
              'Opens in your browser — open the downloaded file and drag VesperTV into Applications, replacing the old one.'),
          TargetPlatform.linux => _updateService.flatpak
              ? tr(
                  'Opens in your browser — close VesperTV, then open the downloaded file with your software app and install it. Your setup stays.')
              : tr(
                  'Opens in your browser — extract the download and run vespertv inside it, replacing the old folder.'),
          _ => tr(
              'Opens in your browser — unzip the download and run VesperTV.exe to update, replacing the old folder.'),
        },
      _Status.readyToInstall => tr(
          'Android will ask you to confirm the install — that\'s normal, not every app can skip it.'),
      _ => null,
    };
    return [
      if (_status == _Status.error) ...[
        Text(
            tr('Something went wrong: {p}',
                {'p': _errorMessage ?? tr('unknown error')}),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 8),
      ],
      _sideBySide([
        ModeButton(
          autofocus: true,
          icon: icon,
          label: label,
          selected: false,
          onTap: () {
            // The rest of this press isn't for the button's next step.
            swallowHeldOk();
            onTap();
          },
        ),
        if (notes != null && notes.releaseNotes.isNotEmpty)
          ModeButton(
            icon: Icons.article_outlined,
            label: tr('Release notes'),
            selected: false,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ReleaseNoteScreen(
                    release: ReleaseNote(
                        version: notes.version,
                        notes: notes.releaseNotes,
                        testBuild: notes.testBuild)))),
          ),
      ]),
      if (_status == _Status.downloading) ...[
        const SizedBox(height: 8),
        LinearProgressIndicator(
            value: _downloadProgress > 0 ? _downloadProgress : null),
      ],
      if (note != null) ...[
        const SizedBox(height: 6),
        Text(note, style: small),
      ],
    ];
  }

  /// [buttons] next to each other, equally wide and as high as the highest
  /// (a long name wraps on a phone).
  Widget _sideBySide(List<Widget> buttons) => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, b) in buttons.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: b),
            ],
          ],
        ),
      );

  /// Two buttons of which one is on, side by side. The one in use has a check
  /// mark: its outline alone is hard to tell from the other's.
  Widget _choices(
          List<
                  ({
                    IconData icon,
                    String label,
                    bool selected,
                    VoidCallback onTap
                  })>
              choices) =>
      _sideBySide([
        for (final c in choices)
          ModeButton(
            icon: c.selected ? Icons.check_circle : c.icon,
            label: c.label,
            selected: c.selected,
            onTap: c.onTap,
          ),
      ]);

  /// Stable / Test builds, under the check (the check button keeps the
  /// first focus).
  List<Widget> _buildChannel(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return [
      Text(tr('Update channel'), style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      _choices([
        (
          icon: Icons.verified_outlined,
          label: tr('Stable'),
          selected: _channel == UpdateChannel.stable,
          onTap: () => _setChannel(UpdateChannel.stable),
        ),
        (
          icon: Icons.science_outlined,
          label: tr('Test builds'),
          selected: _channel == UpdateChannel.test,
          onTap: () => _setChannel(UpdateChannel.test),
        ),
      ]),
      const SizedBox(height: 6),
      Text(
        _channel == UpdateChannel.stable
            ? tr('One tested update a week.')
            : tr(
                'Fixes as soon as they are made, before the weekly update. A test build can have new bugs: send a log if something breaks.'),
        style: small,
      ),
    ];
  }
}
