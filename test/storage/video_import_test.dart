import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/storage/video_import.dart';

base class _PickedVideo extends PlatformFile {
  _PickedVideo({
    required this.name,
    required this.size,
    this.path,
    this.stream,
  });

  @override
  final String name;
  final int size;
  @override
  final String? path;
  final Stream<Uint8List>? stream;

  @override
  Uri get uri =>
      path != null ? Uri.file(path!) : Uri.parse('data:video/mp4;base64,');

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => size;

  @override
  Future<int?> length() async => size;

  @override
  Future<Uint8List> readAsBytes() async {
    final bytes = BytesBuilder();
    await for (final chunk in readAsByteStream()) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  @override
  Stream<Uint8List> readAsByteStream() =>
      stream ?? File(path!).openRead().map(Uint8List.fromList);
}

void main() {
  late Directory temp;
  late String clips;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('spincut-video-import');
    clips = '${temp.path}${Platform.pathSeparator}Clips';
    await Directory(clips).create();
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test(
    'copies into app storage and never overwrites an earlier import',
    () async {
      final source = File('${temp.path}/holiday clip.mov')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final service = VideoImportService(clipsDirectory: () async => clips);
      final picked = _PickedVideo(
        name: 'holiday clip.mov',
        size: 4,
        path: source.path,
      );

      final first = await service.copy(picked);
      final second = await service.copy(picked);

      expect(first, endsWith('holiday_clip.mov'));
      expect(second, endsWith('holiday_clip_1.mov'));
      expect(await File(first).readAsBytes(), [1, 2, 3, 4]);
      expect(await File(second).readAsBytes(), [1, 2, 3, 4]);
      await source.delete();
      expect(await File(first).exists(), isTrue);
    },
  );

  test('streams a picker file when no filesystem path is available', () async {
    final service = VideoImportService(clipsDirectory: () async => clips);
    final imported = await service.copy(
      _PickedVideo(
        name: 'stream.mp4',
        size: 3,
        stream: Stream.value(Uint8List.fromList([7, 8, 9])),
      ),
    );

    expect(await File(imported).readAsBytes(), [7, 8, 9]);
  });

  test('rejects unsupported or empty files without leaving a copy', () async {
    final service = VideoImportService(clipsDirectory: () async => clips);
    await expectLater(
      service.copy(_PickedVideo(name: 'notes.txt', size: 2)),
      throwsA(isA<VideoImportException>()),
    );
    await expectLater(
      service.copy(_PickedVideo(name: 'empty.mp4', size: 0)),
      throwsA(isA<VideoImportException>()),
    );
    expect(await Directory(clips).list().toList(), isEmpty);
  });
}
