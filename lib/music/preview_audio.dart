import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:http/http.dart' as http;

import 'discovery_catalog.dart';
import 'online_music.dart';

/// Converts a downloaded preview into a local MP3 the editor can trim.
typedef Mp3Transcoder = Future<bool> Function(String input, String output);

/// Turns a mainstream preview into a file the spin can actually use.
///
/// The store serves previews as AAC inside an MP4 container. That plays in a
/// browser, but SpinCut's music pipeline is built around a real audio file on
/// disk with a start and end the host can trim, so the preview is downloaded
/// once, re-encoded to MP3 with FFmpeg and kept in the same app-private folder
/// as every other imported song. The download is deleted immediately after.
class PreviewAudio {
  PreviewAudio({http.Client? client, Mp3Transcoder? transcode})
    : _client = client ?? http.Client(),
      _transcode = transcode ?? _ffmpegToMp3;

  final http.Client _client;
  final Mp3Transcoder _transcode;

  /// A 30-second preview is a few hundred kilobytes. This ceiling only exists
  /// so a wrong URL cannot fill the phone.
  static const _maxBytes = 25 * 1024 * 1024;

  Future<OnlineTrack> save(DiscoveryTrack track, String directory) async {
    final uri = Uri.tryParse(track.previewUrl);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const OnlineMusicException(
        'That song has no playable preview to save.',
      );
    }

    final response = await _client.get(
      uri,
      headers: {'User-Agent': 'SpinCut/1.0 (event video booth)'},
    );
    final bytes = response.bodyBytes;
    if (response.statusCode != 200 || bytes.isEmpty) {
      throw const OnlineMusicException(
        'That preview could not be downloaded. Check the connection and try '
        'again.',
      );
    }
    if (bytes.length > _maxBytes) {
      throw const OnlineMusicException('That preview is too large to save.');
    }

    await Directory(directory).create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final stem = _safeName('${track.title} ${track.displayArtist}');
    final separator = Platform.pathSeparator;
    final source = File('$directory$separator${stem}_$stamp.preview');
    final target = File('$directory$separator${stem}_$stamp.mp3');

    try {
      await source.writeAsBytes(bytes, flush: true);
      final converted = await _transcode(source.path, target.path);
      final length = await target.exists() ? await target.length() : 0;
      if (!converted || length == 0) {
        if (await target.exists()) await target.delete();
        throw const OnlineMusicException(
          'That preview could not be converted to MP3.',
        );
      }
      return OnlineTrack(
        id: track.id,
        title: track.title,
        artist: track.artist,
        downloadUrl: track.previewUrl,
        sourceUrl: track.storeUrl,
        credit: [
          if (track.displayArtist.isNotEmpty) track.displayArtist,
          'Preview · Apple Music',
        ].join(' · '),
        mimeType: 'audio/mpeg',
        localPath: target.path,
      );
    } finally {
      if (await source.exists()) await source.delete();
    }
  }

  static Future<bool> _ffmpegToMp3(String input, String output) async {
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      input,
      '-vn',
      '-map',
      'a:0',
      '-c:a',
      'libmp3lame',
      '-b:a',
      '192k',
      '-id3v2_version',
      '3',
      output,
    ]);
    return ReturnCode.isSuccess(await session.getReturnCode());
  }

  static String _safeName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_').trim();
    final trimmed = cleaned.length > 60 ? cleaned.substring(0, 60) : cleaned;
    return trimmed.isEmpty ? 'track' : trimmed.trim();
  }
}
