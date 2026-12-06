import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../capture/aspect_preset.dart';
import '../capture/capture_setup.dart';
import '../edit_plan/edit_plan.dart';
import '../native/spin_native.dart';
import '../storage/clip_storage.dart';
import '../storage/display_path.dart';
import '../ui/screens/editor_screen.dart';
import 'guest_sheet.dart';
import 'session.dart';
import 'video_delivery.dart';
import '../ui/theme/spin_theme.dart';

/// Every spin already recorded, grouped by the guest it belongs to.
Future<void> openSessionGallery(BuildContext context, SessionStore store) =>
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SessionGalleryScreen(store: store)),
    );

class SessionGalleryScreen extends StatefulWidget {
  const SessionGalleryScreen({super.key, required this.store});

  final SessionStore store;

  @override
  State<SessionGalleryScreen> createState() => _SessionGalleryScreenState();
}

class _SessionGalleryScreenState extends State<SessionGalleryScreen> {
  List<File> _orphans = const [];
  int _storageBytes = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final claimed = {
      for (final session in widget.store.sessions) ...session.renderPaths,
    };
    final results = await Future.wait([
      ClipStorage.recentFiles(await ClipStorage.rootRendersPath()),
      ClipStorage.totalStorageBytes(),
    ]);
    if (!mounted) return;
    final files = results[0] as List<File>;
    setState(() {
      _orphans = files.where((f) => !claimed.contains(f.path)).toList();
      _storageBytes = results[1] as int;
    });
  }

  Future<void> _deleteOrphan(String path) async {
    await ClipStorage.discardWithThumbnail(path);
    if (!mounted) return;
    setState(
      () => _orphans = _orphans.where((file) => file.path != path).toList(),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final sessions = widget.store.recentFirst;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) => Scaffold(
        backgroundColor: SpinColors.ink,
        appBar: AppBar(
          title: const Text('GALLERY', style: TextStyle(letterSpacing: 2)),
          actions: [
            IconButton(
              tooltip: 'Refresh gallery',
              icon: const Icon(Icons.refresh),
              onPressed: _load,
            ),
          ],
        ),
        body: SafeArea(
          child: sessions.isEmpty && _orphans.isEmpty
              ? const Center(
                  child: Text(
                    'No spins yet.\nRecord one and it lands here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'STORAGE  ${formatBytes(_storageBytes)}',
                        style: const TextStyle(
                          fontSize: 10,
                          letterSpacing: 1.2,
                          color: Colors.white38,
                        ),
                      ),
                    ),
                    for (final session in sessions)
                      _SessionCard(store: widget.store, session: session),
                    if (_orphans.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      const Text(
                        'UNASSIGNED',
                        style: TextStyle(
                          fontSize: 10,
                          letterSpacing: 1.2,
                          color: Colors.white38,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final file in _orphans)
                        _OrphanTile(
                          file: file,
                          onDeleted: () => _deleteOrphan(file.path),
                        ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.store, required this.session});

  final SessionStore store;
  final SpinSession session;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: SpinColors.surfaceAlt,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Colors.white12),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    session.displayLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
                Text(
                  _stamp(session.createdAt),
                  style: const TextStyle(fontSize: 11, color: Colors.white38),
                ),
              ],
            ),
            if (session.phone.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                session.phone,
                style: const TextStyle(fontSize: 12, color: SpinColors.lime),
              ),
            ],
            if (session.effectLabel.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                session.effectLabel,
                style: const TextStyle(fontSize: 11, color: Colors.white38),
              ),
            ],
            const SizedBox(height: 10),
            if (session.renderPaths.isEmpty)
              const Text(
                'No finished spin yet.',
                style: TextStyle(fontSize: 12, color: Colors.white30),
              )
            else
              for (final path in session.renderPaths.reversed)
                _RenderRow(path: path, session: session, store: store),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () =>
                    openGuestSheet(context, store, existing: session),
                child: const Text('EDIT GUEST'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _stamp(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

class _RenderRow extends StatefulWidget {
  const _RenderRow({
    required this.path,
    required this.session,
    required this.store,
  });

  final String path;
  final SpinSession session;
  final SessionStore store;

  @override
  State<_RenderRow> createState() => _RenderRowState();
}

class _RenderRowState extends State<_RenderRow> {
  bool _missing = false;
  bool _busy = false;

  EditPlan? get _plan => widget.session.planForRender(widget.path);

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final exists = await File(widget.path).exists();
    if (mounted) setState(() => _missing = !exists);
  }

  Future<void> _play() => openVideoPreview(
    context,
    path: widget.path,
    session: widget.session,
    store: widget.store,
  );

  Future<void> _resend() async {
    if (_busy || _missing) return;
    setState(() => _busy = true);
    final result = await const VideoDelivery().deliver(
      video: File(widget.path),
      phone: widget.session.phone,
      title: displayName(widget.path),
    );
    if (!mounted) return;
    widget.store.recordDelivery(widget.session.id, widget.path, result);
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(deliveryMessage(result))));
  }

  Future<void> _edit() async {
    final plan = _plan;
    if (plan == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This older render has no saved edit plan.'),
        ),
      );
      return;
    }
    if (!await File(plan.sourcePath).exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The original recording is no longer available.'),
        ),
      );
      return;
    }
    if (!mounted) return;
    await openEditor(
      context,
      clipPath: plan.sourcePath,
      setup: _setupFor(plan),
      store: widget.store,
      sessionId: widget.session.id,
      initialPlan: plan,
      existingOutputPath: widget.path,
    );
  }

  Future<void> _delete() async {
    final confirmed = await confirmVideoDelete(context);
    if (!confirmed || !mounted) return;
    await ClipStorage.discardWithThumbnail(widget.path);
    if (!mounted) return;
    widget.store.removeRender(widget.session.id, widget.path);
  }

  @override
  Widget build(BuildContext context) {
    final name = displayName(widget.path);
    final delivery = widget.session.deliveryForRender(widget.path);
    final status = delivery == null
        ? (_missing ? 'file gone' : 'tap to play')
        : '${deliveryStatusLabel(delivery.result)} · ${_SessionCard._stamp(delivery.at)}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: _RenderThumbnail(path: widget.path, missing: _missing),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12),
      ),
      subtitle: Text(
        status,
        maxLines: 2,
        style: const TextStyle(fontSize: 11, color: Colors.white30),
      ),
      trailing: _busy
          ? const SizedBox(
              height: 16,
              width: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (value) => switch (value) {
                'send' => _resend(),
                'edit' => _edit(),
                'delete' => _delete(),
                _ => null,
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'send', child: const Text('SEND / SAVE')),
                PopupMenuItem(value: 'edit', child: const Text('REOPEN EDIT')),
                PopupMenuItem(
                  value: 'delete',
                  child: const Text('DELETE VIDEO'),
                ),
              ],
            ),
      onTap: _missing ? null : _play,
    );
  }
}

class _OrphanTile extends StatelessWidget {
  const _OrphanTile({required this.file, required this.onDeleted});

  final File file;
  final Future<void> Function() onDeleted;

  Future<void> _delete(BuildContext context) async {
    if (!await confirmVideoDelete(context) || !context.mounted) return;
    await onDeleted();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: _RenderThumbnail(path: file.path, missing: false),
    title: Text(
      displayName(file.path),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12),
    ),
    onTap: () => openVideoPreview(context, path: file.path),
    trailing: PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert),
      onSelected: (value) async {
        if (value == 'delete') {
          await _delete(context);
        } else {
          final result = await const VideoDelivery().deliver(video: file);
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                result == DeliveryResult.failed
                    ? 'Could not save this video.'
                    : deliveryMessage(result),
              ),
            ),
          );
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'send',
          child: Text(SpinNative.supportsGallery ? 'SEND' : 'SAVE'),
        ),
        const PopupMenuItem(value: 'delete', child: Text('DELETE VIDEO')),
      ],
    ),
  );
}

class _RenderThumbnail extends StatelessWidget {
  const _RenderThumbnail({required this.path, required this.missing});

  static final Map<String, Future<String?>> _loading = {};

  final String path;
  final bool missing;

  @override
  Widget build(BuildContext context) {
    if (missing) {
      return const SizedBox(
        width: 64,
        height: 48,
        child: Icon(Icons.broken_image_outlined, color: Colors.white30),
      );
    }
    return SizedBox(
      width: 64,
      height: 48,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: FutureBuilder<String?>(
          future: _loading.putIfAbsent(
            path,
            () => ClipStorage.thumbnailFor(path),
          ),
          builder: (context, snapshot) {
            final thumbnail = snapshot.data;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (thumbnail != null && File(thumbnail).existsSync())
                  Image.file(File(thumbnail), fit: BoxFit.cover)
                else
                  const ColoredBox(
                    color: Color(0xFF2A2D34),
                    child: Icon(Icons.movie_outlined, color: SpinColors.lime),
                  ),
                const Center(
                  child: Icon(
                    Icons.play_circle_fill,
                    color: Colors.white70,
                    size: 22,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> openVideoPreview(
  BuildContext context, {
  required String path,
  SpinSession? session,
  SessionStore? store,
}) => Navigator.of(context).push(
  MaterialPageRoute(
    builder: (_) => _VideoPreview(path: path, session: session, store: store),
  ),
);

class _VideoPreview extends StatefulWidget {
  const _VideoPreview({required this.path, this.session, this.store});

  final String path;
  final SpinSession? session;
  final SessionStore? store;

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<_VideoPreview> {
  late final VideoPlayerController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(
      File(widget.path),
      // Mix with the booth's music instead of pausing it when tapped.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _controller.initialize();
      await _controller.setLooping(true);
      if (mounted) setState(() {});
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(
          displayName(widget.path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: SpinNative.supportsGallery ? 'Send' : 'Save',
            icon: const Icon(Icons.share_outlined),
            onPressed: () async {
              final result = await const VideoDelivery().deliver(
                video: File(widget.path),
                phone: widget.session?.phone ?? '',
                title: displayName(widget.path),
              );
              final store = widget.store;
              final session = widget.session;
              if (store != null && session != null) {
                store.recordDelivery(session.id, widget.path, result);
              }
              if (!context.mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(deliveryMessage(result))));
            },
          ),
        ],
      ),
      body: Center(
        child: _error != null
            ? Text(_error!, style: const TextStyle(color: Colors.white70))
            : _controller.value.isInitialized
            ? GestureDetector(
                onTap: () {
                  if (_controller.value.isPlaying) {
                    unawaited(_controller.pause());
                  } else {
                    unawaited(_controller.play());
                  }
                  setState(() {});
                },
                child: AspectRatio(
                  aspectRatio: _controller.value.aspectRatio,
                  child: VideoPlayer(_controller),
                ),
              )
            : const CircularProgressIndicator(color: SpinColors.lime),
      ),
      bottomNavigationBar: _controller.value.isInitialized
          ? VideoProgressIndicator(_controller, allowScrubbing: true)
          : null,
    );
  }
}

CaptureSetup _setupFor(EditPlan plan) {
  final ratio = plan.outputWidth / plan.outputHeight;
  final matches = AspectPreset.all.where(
    (preset) => (preset.ratio - ratio).abs() < 0.001,
  );
  final aspect = matches.isEmpty
      ? AspectPreset.noCrop(
          id: 'saved-${plan.outputWidth}x${plan.outputHeight}',
          label: 'SAVED',
        )
      : matches.first;
  return CaptureSetup(
    aspect: aspect,
    effects: plan.effects,
    music: plan.music,
    frame: plan.frame,
    overlay: plan.overlay,
  );
}

Future<bool> confirmVideoDelete(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('DELETE VIDEO?'),
        content: const Text(
          'This permanently removes the finished video and its thumbnail. '
          'The original recording is kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('CANCEL'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    ) ??
    false;

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}
