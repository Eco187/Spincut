import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/music/music_catalog.dart';

void main() {
  group('built-in music library', () {
    test('ships a shelf of tracks, not an empty search box', () {
      expect(kBuiltInTracks.length, greaterThanOrEqualTo(12));
    });

    test('every track has a unique id', () {
      final ids = kBuiltInTracks.map((track) => track.id).toSet();
      expect(ids.length, kBuiltInTracks.length);
    });

    test('every track points at a direct, https audio file', () {
      for (final track in kBuiltInTracks) {
        expect(
          track.downloadUrl,
          startsWith('https://'),
          reason: '${track.title} must be downloadable',
        );
        expect(
          track.downloadUrl.endsWith('.mp3') ||
              track.downloadUrl.endsWith('.ogg') ||
              track.downloadUrl.endsWith('.oga'),
          isTrue,
          reason: '${track.title} should point at an audio file',
        );
      }
    });

    test('every track is royalty-free and carries its credit', () {
      for (final track in kBuiltInTracks) {
        expect(track.license, contains('CC BY'));
        expect(track.licenseUrl, startsWith('https://creativecommons.org/'));
        expect(track.credit, contains(track.artist));
        expect(track.credit, contains(track.license));
      }
    });

    test('filtering matches title, artist, genre and mood', () {
      final track = kBuiltInTracks.first;
      expect(track.matches(''), isTrue);
      expect(track.matches(track.title.toUpperCase()), isTrue);
      expect(track.matches(track.artist), isTrue);
      expect(track.matches(track.genre), isTrue);
      expect(track.matches('__no_such_track__'), isFalse);
    });

    test('converts to the download model without losing attribution', () {
      final builtIn = kBuiltInTracks.first;
      final track = builtIn.toOnlineTrack();

      expect(track.id, builtIn.id);
      expect(track.title, builtIn.title);
      expect(track.downloadUrl, builtIn.downloadUrl);
      expect(track.sourceUrl, builtIn.sourceUrl);
      expect(track.license, builtIn.license);
      expect(track.credit, builtIn.credit);
      expect(track.mimeType, startsWith('audio/'));
    });
  });
}
