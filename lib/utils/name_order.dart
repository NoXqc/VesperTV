/// Name A-Z for names in any script (GitHub #40).
///
/// Code order already puts Latin first and keeps each alphabet in its own
/// block; [nameSortKey] only fixes what falls out of its block or out of its
/// place in it. A plain ASCII name sorts as it always did (lower-cased).
library;

/// [items] by [name], A-Z (Z-A with [descending]); equal names keep the order
/// they came in.
List<T> sortedByName<T>(Iterable<T> items, String Function(T) name,
    {bool descending = false}) {
  final keyed = [
    for (final (i, item) in items.indexed)
      (key: nameSortKey(name(item)), index: i, item: item)
  ]..sort((a, b) {
      final order = a.key.compareTo(b.key);
      if (order == 0) return a.index.compareTo(b.index);
      return descending ? -order : order;
    });
  return [for (final e in keyed) e.item];
}

/// What [name] sorts by (never shown).
String nameSortKey(String name) {
  final lower = name.toLowerCase();
  if (lower.codeUnits.every((u) => u < 0x80)) return lower;
  final out = <int>[];
  for (final u in lower.codeUnits) {
    if (_invisible(u)) {
      continue;
    } else if (u == 0x3000) {
      out.add(0x20); // Ideographic space.
    } else if (u >= 0xFF01 && u <= 0xFF5E) {
      // Full-width Latin letters, digits and signs.
      final ascii = u - 0xFEE0;
      out.add(ascii >= 0x41 && ascii <= 0x5A ? ascii + 0x20 : ascii);
    } else if (u >= 0xFF66 && u <= 0xFF9D) {
      out.add(_halfWidthKana.codeUnitAt(u - 0xFF66));
    } else if (u == 0xFF9E || u == 0xFF9F) {
      _voice(out, semi: u == 0xFF9F);
    } else if (u >= 0x30A1 && u <= 0x30F6) {
      out.add(u - 0x60); // Katakana sorts with its hiragana.
    } else if (u >= 0x1E00 && u <= 0x1EFF) {
      // Latin Extended Additional (Vietnamese) sits after Arabic: keep it
      // with Latin.
      out
        ..add(0x024F)
        ..add(u);
    } else if (_cyrillicAfter[u] case final place?) {
      // After every name that goes on from the letter it follows.
      out.add(place.letter);
      for (var i = 0; i < place.steps; i++) {
        out.add(0xFFFF);
      }
    } else {
      out.add(_unaccented[u] ?? u);
    }
  }
  return String.fromCharCodes(out);
}

/// Direction marks, joiners and the like that providers leave in names: they
/// sent a Latin name past the Greek, Cyrillic and Arabic ones.
bool _invisible(int u) =>
    u == 0x00AD ||
    u == 0x061C ||
    (u >= 0x200B && u <= 0x200F) ||
    (u >= 0x202A && u <= 0x202E) ||
    (u >= 0x2060 && u <= 0x2069) ||
    (u >= 0xFE00 && u <= 0xFE0F) ||
    u == 0xFEFF;

/// Hiragana for the half-width katakana U+FF66 to U+FF9D, in that order.
const _halfWidthKana = 'をぁぃぅぇぉゃゅょっーあいうえおかきくけこさしすせそ'
    'たちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわん';

/// Half-width kana writes the voicing mark as its own character.
void _voice(List<int> out, {required bool semi}) {
  if (out.isEmpty) return;
  final last = String.fromCharCode(out.last);
  if (!semi && 'かきくけこさしすせそたちつてとはひふへほ'.contains(last)) {
    out.last += 1;
  } else if (semi && 'はひふへほ'.contains(last)) {
    out.last += 2;
  } else if (!semi && last == 'う') {
    out.last = 0x3094;
  }
}

/// Accented Greek (Έ sorted before Β) and Russian ё.
const _unaccented = {
  0x0390: 0x03B9, // ΐ
  0x03AC: 0x03B1, // ά
  0x03AD: 0x03B5, // έ
  0x03AE: 0x03B7, // ή
  0x03AF: 0x03B9, // ί
  0x03B0: 0x03C5, // ΰ
  0x03C2: 0x03C3, // ς
  0x03CA: 0x03B9, // ϊ
  0x03CB: 0x03C5, // ϋ
  0x03CC: 0x03BF, // ό
  0x03CD: 0x03C5, // ύ
  0x03CE: 0x03C9, // ώ
  0x0451: 0x0435, // ё
};

/// Ukrainian and Serbian letters Unicode puts after я.
const _cyrillicAfter = {
  0x0491: (letter: 0x0433, steps: 1), // ґ after г
  0x0452: (letter: 0x0434, steps: 1), // ђ after д
  0x0454: (letter: 0x0435, steps: 1), // є after е
  0x0456: (letter: 0x0438, steps: 1), // і after и
  0x0457: (letter: 0x0438, steps: 2), // ї after і
  0x0458: (letter: 0x0438, steps: 3), // ј after ї
  0x0459: (letter: 0x043B, steps: 1), // љ after л
  0x045A: (letter: 0x043D, steps: 1), // њ after н
  0x045B: (letter: 0x0442, steps: 1), // ћ after т
  0x045F: (letter: 0x0447, steps: 1), // џ after ч
};
