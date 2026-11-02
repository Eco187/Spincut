import 'dart:io';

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

  /// Clips captured by the camera, kept until the user deletes them.
  static Future<String> clipsPath() => _ensure(_clipsDirName);

  /// Finished spins, kept until the user deletes them.
  static Future<String> rendersPath() => _ensure(_rendersDirName);

  /// Newest-first MP4s from [directoryPath], skipping anything unreadable.
  static Future<List<File>> recentFiles(String directoryPath) async {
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
