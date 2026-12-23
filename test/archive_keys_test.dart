import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/services/archive_service.dart';

/// Source and row keys are saved (cache rows, resume positions, row order), so
/// keeping them in memory must never change one.
String _hash(String text) =>
    sha1.convert(utf8.encode(text)).toString().substring(0, 12);

MediaServerLogin _login(MediaServerKind kind, String user) =>
    MediaServerLogin(kind: kind, userId: user, token: 't', deviceId: 'd');

void main() {
  test('a source key is the hash of its address, Plex of its user', () {
    const url = 'https://one.example/manifest.json';
    const addon = ArchiveSource(manifestUrl: url, name: 'One');
    expect(addon.key, _hash(url));
    expect(addon.key, _hash(url), reason: 'the kept one');
    expect(addon.copyWith(enabled: false).key, _hash(url));

    // The same address with another login: never each other's key.
    ArchiveSource plex(String user) => ArchiveSource(
        manifestUrl: 'https://plex.example#x',
        name: 'Plex',
        server: _login(MediaServerKind.plex, user));
    expect(plex('a').key, _hash('plex:a'));
    expect(plex('b').key, _hash('plex:b'));
    final jellyfin = ArchiveSource(
        manifestUrl: 'https://plex.example#x',
        name: 'Jellyfin',
        server: _login(MediaServerKind.jellyfin, 'a'));
    expect(jellyfin.key, _hash('https://plex.example#x'));
  });

  test('keys stay right past the number kept', () {
    for (var round = 0; round < 2; round++) {
      for (var i = 0; i < 1200; i++) {
        final url = 'https://s$i.example/manifest.json';
        expect(ArchiveSource(manifestUrl: url, name: '').key, _hash(url));
      }
    }
  });

  test('a row key per kind of row', () {
    const source =
        ArchiveSource(manifestUrl: 'https://one.example', name: 'One');
    const catalog = ArchiveCatalog(
        type: ArchiveType.series,
        id: 'top',
        name: 'Top',
        extra: {'genre': 'Drama'});
    final plain = '${_hash('https://one.example')}|series|top?genre=Drama';
    ArchiveRow row(
            {String? search,
            bool favorites = false,
            List<ArchiveSource>? from,
            HubCollection? collection}) =>
        ArchiveRow(
            source: source,
            catalog: catalog,
            items: const [],
            searchQuery: search,
            isFavorites: favorites,
            itemSources: from,
            collection: collection);
    for (var read = 0; read < 2; read++) {
      expect(row().key, plain);
      expect(row(search: 'x').key, 'search|$plain');
      expect(row(favorites: true, from: const []).key, 'favorites|series');
      expect(row(from: const []).key, 'history|series');
      expect(
          row(collection: const HubCollection(id: 'c', title: 'C', folders: []))
              .key,
          'collection|c');
    }
    final one = row();
    expect(one.key, same(one.key));
  });
}
