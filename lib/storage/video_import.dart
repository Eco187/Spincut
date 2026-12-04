import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'clip_storage.dart';

typedef VideoPick = Future<PlatformFile?> Function();

class VideoImportException implements Exception {
  const VideoImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Copies an existing video into SpinCut-owned storage before it becomes an edit
/// source, so moving the original in the picker cannot break a saved plan.
class VideoImportService {
  const VideoImportService({this.pick, this.clipsDirectory});

  final VideoPick? pick;
  final Future<String> Function()? clipsDirectory;

  Future<PlatformFile?> pickFile() async => await (pick ?? _platformPick)();

  static Future<PlatformFile?> _platformPick() =>
      FilePicker.pickFile(type: FileType.video);

  Future<String> copy(PlatformFile file) async {
    final knownSize = file.lengthSync();
    if (knownSize != null && knownSize <= 0) {
      throw const VideoImportException('That video is empty.');
    }
    final sourceName = file.path != null ? file.path! : file.name;
    final dot = sourceName.lastIndexOf('.');
    final extension = dot > 0 ? sourceName.substring(dot).toLowerCase() : '';
    if (!const {'.mp4', '.mov', '.m4v', '.webm'}.contains(extension)) {
      throw const VideoImportException(
        'Choose an MP4, MOV, M4V or WebM video.',
      );
    }

    final directory = await (clipsDirectory ?? ClipStorage.clipsPath)();
    final rawBase = sourceName.substring(0, dot < 0 ? sourceName.length : dot);
    final base = rawBase.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_').trim();
    final safeBase = base.isEmpty ? 'imported_video' : base;
    final output = await _availablePath(directory, '$safeBase$extension');

    try {
      final sourcePath = file.path;
      if (sourcePath != null) {
        await File(sourcePath).copy(output.path);
      } else {
        final sink = output.openWrite();
        try {
          await sink.addStream(file.readAsByteStream());
        } finally {
          await sink.close();
        }
      }
      if ((await output.stat()).size <= 0) {
        throw const VideoImportException('That video is empty.');
      }
      return output.path;
    } on VideoImportException {
      await _deleteQuietly(output);
      rethrow;
    } on Object catch (error) {
      await _deleteQuietly(output);
      throw VideoImportException('Could not import that video: $error');
    }
  }

  static Future<File> _availablePath(String directory, String name) async {
    final dot = name.lastIndexOf('.');
    final stem = dot < 0 ? name : name.substring(0, dot);
    final extension = dot < 0 ? '' : name.substring(dot);
    for (var index = 0; ; index++) {
      final suffix = index == 0 ? '' : '_$index';
      final file = File(
        '$directory${Platform.pathSeparator}$stem$suffix$extension',
      );
      if (!await file.exists()) return file;
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Nothing was created, or it was already removed.
    }
  }
}
