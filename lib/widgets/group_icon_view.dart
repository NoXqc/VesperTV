// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/streaming_logos.dart';
import '../utils/group_icon.dart';

/// An own Movies / TV Shows group's icon ([GroupIcon]): its symbol, or its
/// picture a little larger than a symbol but in a symbol's place, so the
/// names in the column stay in line. While a picture loads, or when it
/// can't, the plain symbol shows.
class GroupIconView extends StatefulWidget {
  const GroupIconView(
      {super.key,
      required this.icon,
      required this.service,
      required this.size,
      required this.color});

  /// The saved icon; null = automatic.
  final String? icon;

  /// The service whose logo automatic shows ("Netflix", or the group's own
  /// name); null = never a logo.
  final String? service;
  final double size;
  final Color color;

  @override
  State<GroupIconView> createState() => _GroupIconViewState();
}

class _GroupIconViewState extends State<GroupIconView> {
  StreamingLogos? _logos;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(GroupIconView old) {
    super.didUpdateWidget(old);
    _follow();
  }

  /// Only an automatic icon needs the services' list.
  void _follow() {
    final logos = widget.icon == null && widget.service != null
        ? StreamingLogos.instance
        : null;
    if (logos == _logos) return;
    _logos?.removeListener(_changed);
    _logos = logos?..addListener(_changed);
    if (logos != null) unawaited(logos.ensure());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _logos?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final symbol = Icon(GroupIcon.symbolOf(widget.icon) ?? GroupIcon.fallback,
        color: widget.color, size: widget.size);
    final path = _logos?.pathOf(widget.service ?? '');
    final url = GroupIcon.urlOf(widget.icon) ??
        (path == null ? null : GroupIcon.logoUrl(path));
    if (url == null) return symbol;
    final box = widget.size + 6;
    return SizedBox.square(
      dimension: widget.size,
      child: OverflowBox(
        maxWidth: box,
        maxHeight: box,
        child: GroupPicture(url: url, size: box, fallback: symbol),
      ),
    );
  }
}

/// A logo or picture in a small rounded square.
class GroupPicture extends StatelessWidget {
  const GroupPicture(
      {super.key, required this.url, required this.size, this.fallback});

  final String url;
  final double size;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) {
    final other = Center(child: fallback ?? const SizedBox.shrink());
    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.2),
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.contain,
          memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          placeholder: (_, __) => other,
          errorWidget: (_, __, ___) => other,
        ),
      ),
    );
  }
}
