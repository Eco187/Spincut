import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:path_provider/path_provider.dart';

/// Where SpinCut keeps its own media, in files the OS will not purge.
///
/// Recordings and renders used to land in `getTemporaryDirectory()`, which is
/// Android's cache dir under a ~64 MB per-app quota — `installd` deleted a
/// finished render seconds after it appeared on screen. App-private external
/// storage is exempt from that quota while staying under the app's control, so
/// deleting SpinCut removes everything with it.
class ClipStorage {
  const ClipStorage._();

  static const _rootDirName = 'SpinCut';
  static const _clipsDirName = 'Clips';
  static const _rendersDirName = 'Renders';
  static const _musicDirName = 'Music';
  static const _overlaysDirName = 'Overlays';
  static const _thumbnailsDirName = 'Thumbnails';

  /// Clips captured by the camera, kept until the user deletes them.
  static Future<String> clipsPath() => _ensure(_clipsDirName);

  /// Finished spins, kept until the user deletes them.
  static Future<String> rendersPath() => _ensure(_rendersDirName);

  /// Imported songs, copied here so a render never depends on a file the user
  /// can move or delete from Downloads afterwards.
  static Future<String> musicPath() => _ensure(_musicDirName);

  /// Imported logos and decorations, copied here for the same reason songs are.
  static Future<String> overlaysPath() => _ensure(_overlaysDirName);

  /// [rendersPath] for callers that must survive a target without storage, such
  /// as the gallery's orphan scan running inside a widget test.
  static Future<String?> rootRendersPath() async {
    try {
      return await _ensure(_rendersDirName);
    } on Object {
      return null;
    }
  }

  /// The SpinCut root, for sidecar files such as the session log.
  ///
  /// Null on a target with no usable app-private directory (a widget test, or
  /// desktop), so callers can skip persistence rather than crash on it.
  static Future<String?> rootPath() async {
    try {
      final base = await _root();
      return base.path;
    } on Object {
      return null;
    }
  }

  /// Newest-first MP4s from [directoryPath], skipping anything unreadable.
  static Future<List<File>> recentFiles(String? directoryPath) async {
    if (directoryPath == null) return const [];
    final dir = Directory(directoryPath);
    if (!await dir.exists()) return const [];
    final entries = <File>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      if (!entity.path.toLowerCase().endsWith('.mp4')) continue;
      try {
        await entity.stat();
        entries.add(entity);
      } on FileSystemException {
        // Deleted between listing and stat — not worth surfacing.
      }
    }
    entries.sort((a, b) => b.path.compareTo(a.path));
    return entries;
  }

  /// Deletes this clip and the renders derived from it once the plan is done,
  /// so a single recording does not linger as several copies on disk.
  static Future<void> discard(List<String> paths) async {
    for (final path in paths) {
      try {
        await File(path).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  /// Removes guest recordings, finished spins and cached thumbnails while
  /// keeping the event's song, logo and configuration available for reuse.
  static Future<void> purgeGuestMedia() async {
    for (final name in [_clipsDirName, _rendersDirName, _thumbnailsDirName]) {
      final directory = Directory(await _ensure(name));
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        try {
          await entity.delete();
        } on FileSystemException {
          // Already removed by the gallery or another cleanup.
        }
      }
    }
  }

  static Future<void> discardWithThumbnail(String videoPath) async {
    try {
      final thumbnail = await _thumbnailPath(videoPath);
      await discard([videoPath, thumbnail]);
    } on Object {
      await discard([videoPath]);
    }
  }

  static Future<String> _thumbnailPath(String videoPath) async {
    final root = await _root();
    final dir = await _child(root, _thumbnailsDirName);
    final key = _thumbnailKey(videoPath);
    return '${dir.path}${Platform.pathSeparator}$key.jpg';
  }

  static String _thumbnailKey(String path) {
    var hash = BigInt.parse('14695981039346656037');
    final prime = BigInt.parse('1099511628211');
    for (final unit in path.codeUnits) {
      hash ^= BigInt.from(unit);
      hash = (hash * prime) & BigInt.parse('ffffffffffffffff');
    }
    return hash.toRadixString(16);
  }

  static Future<String?> thumbnailFor(String videoPath) async {
    try {
      final output = await _thumbnailPath(videoPath);
      if (await File(output).exists()) return output;
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-ss',
        '0.1',
        '-i',
        videoPath,
        '-frames:v',
        '1',
        '-vf',
        'scale=360:-2',
        '-q:v',
        '4',
        output,
      ]);
      final code = await session.getReturnCode();
      if (!ReturnCode.isSuccess(code)) {
        try {
          await File(output).delete();
        } on FileSystemException {
          // Nothing to clean.
        }
        return null;
      }
      return output;
    } on Object {
      return null;
    }
  }

  static Future<int> totalStorageBytes() async {
    final root = await rootPath();
    if (root == null) return 0;
    Future<int> sizeOf(Directory directory) async {
      var total = 0;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is Directory) {
          total += await sizeOf(entity);
        } else if (entity is File) {
          try {
            total += (await entity.stat()).size;
          } on FileSystemException {
            // Deleted while scanning.
          }
        }
      }
      return total;
    }

    return sizeOf(Directory(root));
  }

  static Future<String> _ensure(String child) async {
    final root = await _root();
    return (await _child(root, child)).path;
  }

  static Future<Directory> _root() async {
    final base = await getExternalStorageDirectory();
    if (base != null) {
      // .../Android/data/<pkg>/files/SpinCut — invisible to other apps, so no
      // storage permission is needed, and outside the cache eviction quota.
      return _child(Directory(base.path), _rootDirName);
    }
    // iOS and any target without app-private external storage.
    return _child(await getApplicationDocumentsDirectory(), _rootDirName);
  }

  static Future<Directory> _child(Directory parent, String name) async {
    final dir = Directory('${parent.path}${Platform.pathSeparator}$name');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }
}
