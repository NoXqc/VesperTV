// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/cyberpunk_palette.dart';
import '../screens/manage/managing_screen.dart';
import '../services/device_memory_service.dart';
import '../services/manage/managing.dart';
import '../utils/desktop_platform.dart';
import 'app_zoom.dart';

/// The gold pill on every screen while a profile of another device is
/// managed here ([Managing]): whose profile this is, and how to finish. In
/// the app root's Stack (main.dart). Never takes the remote's focus; a tap
/// or a click opens the page with Done.
///
/// In the bottom right corner, and only the name after [hintFor]: hold menus
/// reach the bottom of the screen's middle.
class ManagingBanner extends StatefulWidget {
  const ManagingBanner({super.key, required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  static const hintFor = Duration(seconds: 8);

  @override
  State<ManagingBanner> createState() => _ManagingBannerState();
}

class _ManagingBannerState extends State<ManagingBanner> {
  bool _shown = false, _hint = false;
  Timer? _short;

  @override
  void initState() {
    super.initState();
    Managing.instance.addListener(_changed);
    ManagingScreen.showing.addListener(_changed);
  }

  @override
  void dispose() {
    Managing.instance.removeListener(_changed);
    ManagingScreen.showing.removeListener(_changed);
    _short?.cancel();
    super.dispose();
  }

  void _changed() {
    final shown = Managing.on && !ManagingScreen.showing.value;
    if (shown && !_shown) {
      _hint = true;
      _short?.cancel();
      _short = Timer(ManagingBanner.hintFor, () {
        if (mounted) setState(() => _hint = false);
      });
    } else if (!shown) {
      _short?.cancel();
    }
    if (mounted) setState(() => _shown = shown);
  }

  @override
  Widget build(BuildContext context) {
    final now = Managing.instance.now;
    if (now == null || !_shown) return const SizedBox.shrink();
    final tv = DeviceTypeService.television || isAppleTv;
    final media = MediaQuery.of(context);
    final phone = !tv && media.size.shortestSide * AppZoom.drawn < 600;
    final name = {'name': now.name};
    return Positioned(
      left: 12,
      right: phone ? 12 : 16,
      // Above a phone's tab bar.
      bottom: phone ? media.viewPadding.bottom + 92 : 14,
      child: Align(
        alignment: phone ? Alignment.center : Alignment.centerRight,
        child: GestureDetector(
          key: const ValueKey('managing-banner'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            final nav = widget.navigatorKey.currentState;
            if (nav != null) unawaited(ManagingScreen.open(nav));
          },
          // Above the navigator: no Material here (RemoteAssistBanner).
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xE6000000),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: vesperGold, width: 1.5),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.manage_accounts, color: vesperGold, size: 18),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    !tv
                        ? tr('Managing {name} · Press here to finish', name)
                        : _hint
                            ? tr(
                                'Managing {name} · Back from the tabs to finish',
                                name)
                            : tr('Managing {name}', name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: vesperGold,
                        fontSize: 14,
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
