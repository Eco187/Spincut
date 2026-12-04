import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:spincut/music/discovery_catalog.dart';
import 'package:spincut/music/online_music.dart';
import 'package:spincut/music/preview_audio.dart';

const _track = DiscoveryTrack(
  id: '7',
  title: 'Test Hit',
  artist: 'Test Artist',
  album: 'Test Album',
  genre: 'Amapiano',
  artworkUrl: '',
  previewUrl: 'https://example.com/preview.m4a',
  storeUrl: 'https://music.apple.com/track/7',
);

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('spin_preview_');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('a preview is downloaded, converted and kept as an MP3', () async {
    Uri? requested;
    String? convertedFrom;
    final service = PreviewAudio(
      client: MockClient((request) async {
        requested = request.url;
        return http.Response.bytes([1, 2, 3, 4], 200);
      }),
      transcode: (input, output) async {
        convertedFrom = input;
        await File(output).writeAsBytes([9, 9, 9]);
        return true;
      },
    );

    final saved = await service.save(_track, directory.path);

    expect(requested.toString(), 'https://example.com/preview.m4a');
    expect(convertedFrom, endsWith('.preview'));
    expect(saved.localPath, endsWith('.mp3'));
    expect(saved.mimeType, 'audio/mpeg');
    expect(saved.title, 'Test Hit');
    expect(saved.artist, 'Test Artist');
    expect(saved.credit, contains('Apple Music'));
    expect(await File(saved.localPath).length(), 3);
    // The downloaded container is discarded; only the MP3 survives.
    final files = directory.listSync().whereType<File>().toList();
    expect(files, hasLength(1));
    expect(files.single.path, saved.localPath);
  });

  test('a failed download leaves nothing behind', () async {
    final service = PreviewAudio(
      client: MockClient((_) async => http.Response('gone', 404)),
      transcode: (_, _) async => true,
    );

    await expectLater(
      service.save(_track, directory.path),
      throwsA(isA<OnlineMusicException>()),
    );
    expect(directory.listSync(), isEmpty);
  });

  test('a failed conversion deletes the half-written file', () async {
    final service = PreviewAudio(
      client: MockClient((_) async => http.Response.bytes([1, 2, 3], 200)),
      transcode: (_, output) async {
        await File(output).writeAsBytes([0, 0]);
        return false;
      },
    );

    await expectLater(
      service.save(_track, directory.path),
      throwsA(isA<OnlineMusicException>()),
    );
    expect(directory.listSync(), isEmpty);
  });

  test('a preview URL that is not http is refused', () async {
    var called = false;
    final service = PreviewAudio(
      client: MockClient((_) async {
        called = true;
        return http.Response('', 200);
      }),
    );

    await expectLater(
      service.save(
        const DiscoveryTrack(
          id: 'x',
          title: 'Bad',
          artist: '',
          album: '',
          genre: '',
          artworkUrl: '',
          previewUrl: 'javascript:alert(1)',
          storeUrl: '',
        ),
        directory.path,
      ),
      throwsA(isA<OnlineMusicException>()),
    );
    expect(called, isFalse);
  });
}
