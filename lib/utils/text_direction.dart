import 'package:flutter/widgets.dart' show TextDirection;
import 'package:intl/intl.dart' show Bidi;

/// Right to left for a text that is mostly Arabic, Hebrew or Persian (a
/// description from TMDB or the provider), whatever the app's language; null =
/// the page's own direction.
TextDirection? directionOf(String text) =>
    Bidi.detectRtlDirectionality(text) ? TextDirection.rtl : null;
