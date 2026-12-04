import 'dart:convert';

import 'package:http/http.dart' as http;

/// A mainstream song found through the iTunes Search API.
///
/// It carries the track metadata, artwork and a 30-second preview. [previewUrl]
/// is what [PreviewAudio] downloads and converts to MP3, so the host can trim
/// the part they want and put it under the spin.
class DiscoveryTrack {
  const DiscoveryTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.artworkUrl,
    required this.previewUrl,
    required this.storeUrl,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String genre;

  /// 300×300 artwork when Apple supplied it, otherwise empty.
  final String artworkUrl;

  /// The 30-second clip served by the store. Downloaded and re-encoded to MP3
  /// before it reaches the editor.
  final String previewUrl;

  /// The song's page in the store, for the host's reference.
  final String storeUrl;

  String get displayArtist => artist.isEmpty ? 'Unknown artist' : artist;

  String get subtitle {
    final parts = [if (album.isNotEmpty) album, if (genre.isNotEmpty) genre];
    return parts.isEmpty ? 'Mainstream track' : parts.join(' · ');
  }
}

class DiscoveryException implements Exception {
  const DiscoveryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Searches mainstream music through Apple's public iTunes Search API.
///
/// The API needs no key, which keeps the prototype free. Results carry the
/// 30-second preview that [PreviewAudio] turns into a local MP3.
class DiscoveryService {
  DiscoveryService({http.Client? client, this.country = 'ZA'})
    : _client = client ?? http.Client();

  final http.Client _client;

  /// The storefront to search. South Africa gives Amapiano and Afrobeats a
  /// fair showing while still returning international hits.
  final String country;

  /// The shelf shown before the host types anything.
  static const List<String> trendingTerms = [
    'Amapiano',
    'Afrobeats',
    'Drake',
    'Party hits',
    'Wedding songs',
    'Gospel',
    'Hip-Hop',
    'R&B',
    'Maskandi',
  ];

  Future<List<DiscoveryTrack>> search(String query, {int limit = 25}) async {
    final term = query.trim();
    if (term.isEmpty) return const [];
    final uri = Uri.https('itunes.apple.com', '/search', {
      'term': term,
      'media': 'music',
      'entity': 'song',
      'limit': '$limit',
      'country': country,
    });
    final response = await _client.get(
      uri,
      headers: {
        'Accept': 'application/json',
        'User-Agent': 'SpinCut/1.0 (event video booth)',
      },
    );
    if (response.statusCode != 200) {
      throw const DiscoveryException(
        'Mainstream search is unavailable right now. Try again in a moment.',
      );
    }
    final decoded = _decode(response.body);
    final results = decoded['results'];
    if (results is! List) {
      throw const DiscoveryException(
        'Mainstream search returned an unexpected response.',
      );
    }

    final seen = <String>{};
    final tracks = <DiscoveryTrack>[];
    for (final item in results.whereType<Map>()) {
      final preview = (item['previewUrl'] as String? ?? '').trim();
      // A result without a preview cannot be auditioned, which is the whole
      // point of the Discover shelf.
      if (preview.isEmpty) continue;
      final id = '${item['trackId'] ?? preview}';
      if (!seen.add(id)) continue;
      final artwork = (item['artworkUrl100'] as String? ?? '').replaceAll(
        '100x100bb',
        '300x300bb',
      );
      tracks.add(
        DiscoveryTrack(
          id: id,
          title: (item['trackName'] as String? ?? 'Unknown track').trim(),
          artist: (item['artistName'] as String? ?? '').trim(),
          album: (item['collectionName'] as String? ?? '').trim(),
          genre: (item['primaryGenreName'] as String? ?? '').trim(),
          artworkUrl: artwork,
          previewUrl: preview,
          storeUrl: (item['trackViewUrl'] as String? ?? '').trim(),
        ),
      );
    }
    return tracks;
  }

  static Map<String, dynamic> _decode(String body) {
    try {
      final value = jsonDecode(body);
      if (value is Map<String, dynamic>) return value;
    } on Object {
      // Reported as a user-facing failure below.
    }
    throw const DiscoveryException(
      'Mainstream search returned an invalid response.',
    );
  }
}
