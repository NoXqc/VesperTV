import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/live_group_sort.dart';

/// GitHub #40: Name A-Z keeps each alphabet together, Latin first, and in
/// order inside it.
List<String> _az(List<String> names) =>
    LiveGroupSort.aToZ.sorted(names, (n) => n);

void main() {
  test('an invisible direction mark does not send a name past other scripts',
      () {
    expect(_az(['Новости', 'CNN', '‎BBC', 'ARTE']),
        ['ARTE', '‎BBC', 'CNN', 'Новости']);
  });

  test('Japanese after Latin: kana together, full and half width included', () {
    final sorted = _az([
      '[JAPAN] 日テレ',
      '[JAPAN] ﾌｼﾞ',
      '[JAPAN] ひかり',
      '[JAPAN] TBS',
      '[JAPAN] テレ東',
      '[JAPAN] ＭＴＶ',
      '[JAPAN] Music Air',
    ]);
    expect(sorted, [
      '[JAPAN] ＭＴＶ',
      '[JAPAN] Music Air',
      '[JAPAN] TBS',
      '[JAPAN] テレ東',
      '[JAPAN] ひかり',
      '[JAPAN] ﾌｼﾞ',
      '[JAPAN] 日テレ',
    ]);
  });

  test('accented Greek sorts with its letter', () {
    expect(_az(['Έψιλον', 'Βήτα', 'Άλφα']), ['Άλφα', 'Βήτα', 'Έψιλον']);
  });

  test('Ukrainian letters sort in their alphabet', () {
    expect(_az(['Київ', 'Їжак', 'Інтер', 'Європа', 'Ера', 'Ґанок', 'Гонка']),
        ['Гонка', 'Ґанок', 'Ера', 'Європа', 'Інтер', 'Їжак', 'Київ']);
  });

  test('plain Latin names keep the order they had; Z-A is the reverse', () {
    const names = [
      'zee TV',
      '|UK| One',
      'abc',
      'ABC News',
      '4K Sports',
      '[EN] Fox',
      'Élite',
      'Discovery',
    ];
    final before = [...names]
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    expect(_az(names), before);
    expect(LiveGroupSort.zToA.sorted(names, (n) => n), before.reversed);
    expect(LiveGroupSort.provider.sorted(names, (n) => n), names);
  });
}
