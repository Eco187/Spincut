import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:spincut/music/discovery_catalog.dart';

void main() {
  test('search parses mainstream results and upgrades the artwork', () async {
    Uri? seen;
    final client = MockClient((request) async {
      seen = request.url;
      return http.Response(
        jsonEncode({
          'resultCount': 2,
          'results': [
            {
              'trackId': 1,
              'trackName': 'Amapiano Anthem',
              'artistName': 'DJ Test',
              'collectionName': 'Night Drive',
              'primaryGenreName': 'Amapiano',
              'artworkUrl100': 'https://example.com/100x100bb.jpg',
              'previewUrl': 'https://example.com/preview.m4a',
              'trackViewUrl': 'https://music.apple.com/track/1',
            },
            {
              'trackId': 2,
              'trackName': 'No Preview',
              'artistName': 'Nobody',
              'previewUrl': '',
            },
          ],
        }),
        200,
      );
    });
    final service = DiscoveryService(client: client, country: 'ZA');

    final tracks = await service.search('Amapiano');

    expect(tracks, hasLength(1));
    expect(tracks.single.title, 'Amapiano Anthem');
    expect(tracks.single.artist, 'DJ Test');
    expect(tracks.single.album, 'Night Drive');
    expect(tracks.single.genre, 'Amapiano');
    expect(tracks.single.artworkUrl, 'https://example.com/300x300bb.jpg');
    expect(seen!.queryParameters['term'], 'Amapiano');
    expect(seen!.queryParameters['media'], 'music');
    expect(seen!.queryParameters['entity'], 'song');
    expect(seen!.queryParameters['country'], 'ZA');
  });

  test('a repeated track is only shown once', () async {
    final result = {
      'trackId': 9,
      'trackName': 'Same Song',
      'artistName': 'Same Artist',
      'previewUrl': 'https://example.com/same.m4a',
    };
    final service = DiscoveryService(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'results': [result, result],
          }),
          200,
        ),
      ),
    );

    expect(await service.search('Same'), hasLength(1));
  });

  test('a blank search does not touch the network', () async {
    var called = false;
    final service = DiscoveryService(
      client: MockClient((_) async {
        called = true;
        return http.Response('{}', 200);
      }),
    );

    expect(await service.search('   '), isEmpty);
    expect(called, isFalse);
  });

  test('a failed search becomes a friendly exception', () async {
    final service = DiscoveryService(
      client: MockClient((_) async => http.Response('nope', 503)),
    );

    await expectLater(
      service.search('Drake'),
      throwsA(isA<DiscoveryException>()),
    );
  });

  test('an invalid payload is rejected rather than shown as empty', () async {
    final service = DiscoveryService(
      client: MockClient((_) async => http.Response('not json', 200)),
    );

    await expectLater(
      service.search('Drake'),
      throwsA(isA<DiscoveryException>()),
    );
  });
}
