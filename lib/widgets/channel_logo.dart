// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/logo_files.dart';

/// A channel's logo in a list row (the guide, the live list): from its file
/// when this device has it ([LogoFiles]), else through the picture cache.
///
/// Decoded at [width], the box's, not the file's (often 500-1000 px):
/// full-size logos filled the weak boxes' image cache, so rows coming into
/// view decoded them again (Homatics, 2026-11-12). Width only: with a height
/// too the decode is stretched to that exact square.
///
/// No fade: every row coming into view redrew the screen for a second (the
/// package's fade-out of an empty placeholder), all the way through a held
/// Down (Homatics, measured 2026-12-26).
class ChannelLogo extends StatefulWidget {
  const ChannelLogo({
    super.key,
    required this.url,
    required this.width,
    this.placeholder,
    required this.error,
  });

  final String url;
  final double width;

  /// While it loads.
  final WidgetBuilder? placeholder;

  /// It doesn't load.
  final WidgetBuilder error;

  @override
  State<ChannelLogo> createState() => _ChannelLogoState();
}

class _ChannelLogoState extends State<ChannelLogo> {
  /// Asked once per logo: a row on screen never changes over (a blank frame).
  late File? _file = LogoFiles.of(widget.url);

  @override
  void didUpdateWidget(ChannelLogo old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _file = LogoFiles.of(widget.url);
  }

  @override
  Widget build(BuildContext context) {
    final width =
        (widget.width * MediaQuery.devicePixelRatioOf(context)).round();
    final file = _file;
    final placeholder = widget.placeholder;
    if (file == null) return _cached(width);
    return Image(
      image: ResizeImage.resizeIfNeeded(width, null, FileImage(file)),
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      frameBuilder: placeholder == null
          ? null
          : (context, child, frame, sync) =>
              sync || frame != null ? child : placeholder(context),
      errorBuilder: (_, __, ___) {
        LogoFiles.forget(widget.url);
        return _cached(width);
      },
    );
  }

  Widget _cached(int width) => CachedNetworkImage(
        imageUrl: widget.url,
        fit: BoxFit.contain,
        memCacheWidth: width,
        placeholder: widget.placeholder == null
            ? null
            : (context, _) => widget.placeholder!(context),
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        errorWidget: (context, _, __) => widget.error(context),
      );
}
