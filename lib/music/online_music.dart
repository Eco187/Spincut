import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class OnlineTrack {
  const OnlineTrack({
    required this.id,
    required this.title,
    required this.downloadUrl,
    required this.sourceUrl,
    this.artist = '',
    this.license = '',
    this.licenseUrl = '',
    this.credit = '',
    this.mimeType = '',
    this.localPath = '',
  });

  final String id;
  final String title;
  final String downloadUrl;
  final String sourceUrl;
  final String artist;
  final String license;
  final String licenseUrl;
  final String credit;
  final String mimeType;
  final String localPath;

  String get displayArtist => artist.isEmpty ? 'Unknown artist' : artist;

  OnlineTrack copyWith({String? localPath}) => OnlineTrack(
    id: id,
    title: title,
    downloadUrl: downloadUrl,
    sourceUrl: sourceUrl,
    artist: artist,
    license: license,
    licenseUrl: licenseUrl,
    credit: credit,
    mimeType: mimeType,
    localPath: localPath ?? this.localPath,
  );
}

class OnlineMusicException implements Exception {
  const OnlineMusicException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Search and download freely licensed audio from Wikimedia Commons.
class OnlineMusicService {
  OnlineMusicService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _maxDownloadBytes = 75 * 1024 * 1024;

  Future<List<OnlineTrack>> search(String query) async {
    final term = query.trim();
    if (term.isEmpty) return const [];
    final uri = Uri.https('commons.wikimedia.org', '/w/api.php', {
      'action': 'query',
      'format': 'json',
      'formatversion': '2',
      'generator': 'search',
      'gsrsearch': '$term filetype:audio',
      'gsrnamespace': '6',
      'gsrlimit': '20',
      'prop': 'imageinfo',
      'iiprop': 'url|mime|size|extmetadata',
      'origin': '*',
    });
    final response = await _client.get(
      uri,
      headers: {'User-Agent': 'SpinCut/1.0 (event video booth)'},
    );
    if (response.statusCode != 200) {
      throw const OnlineMusicException('Online music search is unavailable.');
    }
    final decoded = _decode(response.body);
    final pages = decoded['query'] is Map
        ? (decoded['query'] as Map)['pages']
        : null;
    if (pages is! List) return const [];

    final tracks = <OnlineTrack>[];
    for (final page in pages.whereType<Map>()) {
      final info = page['imageinfo'];
      if (info is! List || info.isEmpty || info.first is! Map) continue;
      final media = info.first as Map;
      final mime = media['mime'] as String? ?? '';
      if (!mime.startsWith('audio/')) continue;
      final url = media['url'] as String? ?? '';
      final source = media['descriptionurl'] as String? ?? '';
      if (url.isEmpty) continue;
      final metadata = media['extmetadata'] is Map
          ? media['extmetadata'] as Map
          : const {};
      final artist = _plain(metadata['Artist']?['value']);
      final license = _plain(metadata['LicenseShortName']?['value']);
      final licenseUrl = _plain(metadata['LicenseUrl']?['value']);
      final credit = [
        if (artist.isNotEmpty) artist,
        if (license.isNotEmpty) license,
        'Wikimedia Commons',
      ].join(' · ');
      tracks.add(
        OnlineTrack(
          id: '${page['pageid'] ?? url}',
          title: _plain(page['title']).replaceFirst(RegExp(r'^File:'), ''),
          artist: artist,
          downloadUrl: url,
          sourceUrl: source,
          license: license,
          licenseUrl: licenseUrl,
          credit: credit,
          mimeType: mime,
        ),
      );
    }
    return tracks;
  }

  Future<OnlineTrack> download(OnlineTrack track, String directory) async {
    final request = http.Request('GET', Uri.parse(track.downloadUrl))
      ..headers['User-Agent'] = 'SpinCut/1.0 (event video booth)';
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      throw const OnlineMusicException('That track could not be downloaded.');
    }
    final length = response.contentLength ?? 0;
    if (length > _maxDownloadBytes) {
      throw const OnlineMusicException('That audio file is too large.');
    }

    await Directory(directory).create(recursive: true);
    final extension = _extension(track);
    final name = _safeName(track.title);
    final target = File(
      '$directory${Platform.pathSeparator}'
      '${name}_${DateTime.now().millisecondsSinceEpoch}.$extension',
    );
    final temp = File('${target.path}.part');
    var bytes = 0;
    try {
      final sink = temp.openWrite();
      await for (final chunk in response.stream) {
        bytes += chunk.length;
        if (bytes > _maxDownloadBytes) {
          await sink.close();
          throw const OnlineMusicException('That audio file is too large.');
        }
        sink.add(chunk);
      }
      await sink.close();
      if (bytes == 0) {
        throw const OnlineMusicException('That audio file is empty.');
      }
      await temp.rename(target.path);
      return track.copyWith(localPath: target.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  static Uri youtubeSearchUri(String query) =>
      Uri.https('www.youtube.com', '/results', {'search_query': query.trim()});

  static Map<String, dynamic> _decode(String body) {
    try {
      final value = jsonDecode(body);
      if (value is Map<String, dynamic>) return value;
    } on Object {
      // Reported as a user-facing search failure below.
    }
    throw const OnlineMusicException(
      'Online music returned an invalid response.',
    );
  }

  static String _plain(Object? value) {
    if (value == null) return '';
    return value
        .toString()
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&#039;', "'")
        .replaceAll('&quot;', '"')
        .trim();
  }

  static String _safeName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_').trim();
    return cleaned.isEmpty ? 'track' : cleaned;
  }

  static String _extension(OnlineTrack track) {
    final path = Uri.tryParse(track.downloadUrl)?.path ?? '';
    final dot = path.lastIndexOf('.');
    if (dot > 0 && dot < path.length - 1) {
      return path.substring(dot + 1).toLowerCase();
    }
    return switch (track.mimeType) {
      'audio/mpeg' => 'mp3',
      'audio/ogg' => 'ogg',
      'audio/flac' => 'flac',
      'audio/wav' || 'audio/x-wav' => 'wav',
      _ => 'audio',
    };
  }
}
