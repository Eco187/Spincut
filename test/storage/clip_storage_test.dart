import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// The platform interface arrives transitively via path_provider, so it is not
// listed in pubspec; faking it is what keeps this test off a real device.
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:spincut/storage/clip_storage.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.temp);

  final String temp;

  @override
  Future<String?> getTemporaryPath() async => temp;

  @override
  Future<String?> getApplicationDocumentsPath() async => '$temp/documents';

  @override
  Future<String?> getExternalStoragePath() async => '$temp/external';

  @override
  Future<List<String>?> getExternalCachePaths() async => [];

  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => [];

  @override
  Future<String?> getApplicationSupportPath() async => '$temp/support';

  @override
  Future<String?> getLibraryPath() async => '$temp/library';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PathProviderPlatform.instance = _FakePathProvider('/tmp/spincut-test');
  });

  // The point of ClipStorage is that media stops living where Android's cache
  // eviction can delete it, so the folder names are the contract with #4.
  group('ClipStorage', () {
    test('uses app-private external storage, not the cache dir', () async {
      final sep = Platform.pathSeparator;
      final clips = await ClipStorage.clipsPath();
      final renders = await ClipStorage.rendersPath();

      expect(clips, endsWith('SpinCut${sep}Clips'));
      expect(renders, endsWith('Renders'));
      expect(clips, startsWith('/tmp/spincut-test/external'));
      expect(clips, isNot(contains('cache')));
    });

    test('purges guest media but keeps event music and logos', () async {
      final root = await Directory.systemTemp.createTemp('spincut-purge');
      PathProviderPlatform.instance = _FakePathProvider(root.path);
      try {
        final base = await ClipStorage.rootPath();
        final sep = Platform.pathSeparator;
        for (final name in [
          'Clips',
          'Renders',
          'Thumbnails',
          'Music',
          'Overlays',
        ]) {
          await Directory('$base$sep$name').create(recursive: true);
          await File('$base$sep$name${sep}keep-or-delete.bin')
              .writeAsBytes([1]);
        }

        await ClipStorage.purgeGuestMedia();

        for (final name in ['Clips', 'Renders', 'Thumbnails']) {
          expect(Directory('$base$sep$name').listSync(), isEmpty);
        }
        expect(
          File('$base${sep}Music${sep}keep-or-delete.bin').existsSync(),
          isTrue,
        );
        expect(
          File('$base${sep}Overlays${sep}keep-or-delete.bin').existsSync(),
          isTrue,
        );
      } finally {
        if (root.existsSync()) root.deleteSync(recursive: true);
      }
    });

    test('recentFiles tolerates a folder that does not exist yet', () async {
      expect(await ClipStorage.recentFiles('/no/such/dir'), isEmpty);
    });
  });
}
