import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:spincut/music/discovery_catalog.dart';
import 'package:spincut/music/online_music.dart';
import 'package:spincut/music/online_music_sheet.dart';
import 'package:spincut/music/preview_audio.dart';

DiscoveryService _discoveryReturning(List<Map<String, Object?>> results) =>
    DiscoveryService(
      client: MockClient(
        (_) async => http.Response(jsonEncode({'results': results}), 200),
      ),
    );

DiscoveryService _failingDiscovery() => DiscoveryService(
  client: MockClient((_) async => http.Response('down', 503)),
);

class _FakePreview extends PreviewAudio {
  @override
  Future<OnlineTrack> save(DiscoveryTrack track, String directory) async =>
      OnlineTrack(
        id: track.id,
        title: track.title,
        artist: track.artist,
        downloadUrl: track.previewUrl,
        sourceUrl: track.storeUrl,
        mimeType: 'audio/mpeg',
        localPath: '$directory${Platform.pathSeparator}${track.id}.mp3',
      );
}

const _hit = {
  'trackId': 7,
  'trackName': 'Test Hit',
  'artistName': 'Test Artist',
  'collectionName': 'Test Album',
  'primaryGenreName': 'Amapiano',
  'previewUrl': 'https://example.com/preview.m4a',
};

void main() {
  testWidgets('the screen opens on real songs that can be used', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: OnlineMusicSheet(
          discovery: _discoveryReturning([_hit]),
          preview: _FakePreview(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No empty search box: the shelf is already populated.
    expect(find.text('Test Hit'), findsOneWidget);
    expect(find.text('Test Artist'), findsOneWidget);
    expect(find.textContaining('AMAPIANO'), findsOneWidget);
    expect(find.text('30S'), findsOneWidget);
    // Every result is usable, not just auditionable.
    expect(find.text('USE'), findsOneWidget);
    expect(find.textContaining('converted to MP3'), findsOneWidget);
  });

  testWidgets('USE saves the song and returns it to the event', (
    WidgetTester tester,
  ) async {
    // Real I/O cannot complete inside testWidgets' fake async zone, so the
    // temp folder is created synchronously.
    final directory = Directory.systemTemp.createTempSync('spin_sheet_');
    addTearDown(() => directory.deleteSync(recursive: true));

    OnlineTrack? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<OnlineTrack>(
                MaterialPageRoute(
                  builder: (_) => OnlineMusicSheet(
                    discovery: _discoveryReturning([_hit]),
                    preview: _FakePreview(),
                    musicDirectory: () async => directory.path,
                  ),
                ),
              );
            },
            child: const Text('open music'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open music'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USE'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.title, 'Test Hit');
    expect(result!.localPath, endsWith('.mp3'));
    expect(find.text('open music'), findsOneWidget);
  });

  testWidgets('a trending chip searches that mood', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: OnlineMusicSheet(
          discovery: _discoveryReturning([_hit]),
          preview: _FakePreview(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Afrobeats'));
    await tester.pumpAndSettle();

    expect(find.textContaining('AFROBEATS'), findsOneWidget);
    expect(find.text('Test Hit'), findsOneWidget);
  });

  testWidgets('a failed search explains itself and stays usable', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: OnlineMusicSheet(
          discovery: _failingDiscovery(),
          preview: _FakePreview(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Mainstream search is unavailable'),
      findsOneWidget,
    );
    // The search field is still there, so the host can try again.
    expect(find.byType(TextField), findsOneWidget);
  });
}
