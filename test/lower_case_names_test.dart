import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/utils/lower_case_names.dart';

/// Multiview > Search and add: the kept lower-case names answer as
/// `name.toLowerCase().contains(query.toLowerCase())` over the list did.
void main() {
  Channel channel(int i, String name, String group) => Channel(
      id: 'p::$i',
      rawId: '$i',
      playlistId: 'p',
      name: name,
      group: group,
      url: 'https://example.test/$i');

  final channels = [
    channel(1, 'US| ESPN ᴴᴰ', 'USA'),
    channel(2, 'espn 2', 'USA'),
    channel(3, 'ESPN 2', 'Canada'),
    channel(4, 'RDS Été', 'Canada'),
    channel(5, 'ΣΚΑΪ Σπορ', 'Greece'),
    channel(6, 'İstanbul TV', ''),
  ];

  List<Channel> before(String query, [bool Function(Channel)? only]) => channels
      .where(only ?? (_) => true)
      .where((c) =>
          query.isEmpty || c.name.toLowerCase().contains(query.toLowerCase()))
      .toList();

  test('the same channels, in the same order', () {
    final names = LowerCaseNames(channels);
    bool canada(Channel c) => c.group == 'Canada';
    // Twice: made, then kept.
    for (var round = 0; round < 2; round++) {
      for (final q in [
        '',
        'espn',
        'ESPN',
        'N 2',
        'été',
        'ÉTÉ',
        'σπορ',
        'i̇',
        'x'
      ]) {
        expect(names.search(q), before(q), reason: '"$q" round $round');
        expect(names.search(q, only: canada), before(q, canada),
            reason: '"$q" in Canada, round $round');
      }
    }
    expect(names.search('espn').map((c) => c.id), ['p::1', 'p::2', 'p::3']);
  });

  test('a channel renamed meanwhile is found by its new name', () {
    final names = LowerCaseNames(channels);
    expect(names.search('rds'), [channels[3]]);
    channels[3].nameOverride = 'Sports FR';
    addTearDown(() => channels[3].nameOverride = null);
    expect(names.search('rds'), isEmpty);
    expect(names.search('sports fr'), [channels[3]]);
  });
}
