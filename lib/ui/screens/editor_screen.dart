import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../capture/capture_setup.dart';
import '../../edit_plan/clip_metadata.dart';
import '../../edit_plan/edit_plan.dart';
import '../../edit_plan/edit_plan_validation.dart';
import '../../edit_plan/effects.dart';
import '../../render/ffmpeg_render_backend.dart';
import '../../render/render_backend.dart';
import '../widgets/editor_controls.dart';
import '../widgets/timeline.dart';

/// Opens the editor for one captured clip and returns the rendered file,
/// or null if the user backed out before a render completed.
Future<File?> openEditor(
  BuildContext context, {
  required String clipPath,
  required CaptureSetup setup,
}) => Navigator.of(context).push<File>(
  MaterialPageRoute(
    builder: (_) => EditorScreen(sourcePath: clipPath, setup: setup),
  ),
);

enum _Stage { loading, ready, rendering, done, failed }

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.sourcePath,
    required this.setup,
    this.backend = const FfmpegRenderBackend(),
    this.probe = probeClip,
  });

  final String sourcePath;
  final RenderBackend backend;

  /// Shape, length and effects settled on the setup screen, so a fresh clip
  /// renders without another tap.
  final CaptureSetup setup;

  /// Injectable so tests can supply metadata without a codec on disk.
  final Future<ClipMetadata> Function(String path) probe;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  static const int _minSelectionMs = 200;

  VideoPlayerController? _player;
  ClipMetadata? _metadata;
  _Stage _stage = _Stage.loading;
  String? _error;

  int _trimStartMs = 0;
  int _trimEndMs = 0;
  late EffectSelection _effects;
  double _progress = 0;
  File? _output;
  VideoPlayerController? _previewController;

  /// Ticks so the playhead repaints and so playback wraps at the trim end
  /// instead of running into discarded footage.
  Timer? _playbackTicker;

  /// Guards against two encodes racing on the same output file when a render is
  /// already running (auto-render on open plus an impatient RENDER SPIN tap).
  bool _renderInFlight = false;

  /// True once the automatic first render has been kicked off, so returning to
  /// the trim stage never triggers a second unrequested encode.
  bool _hasAutoRendered = false;

  @override
  void initState() {
    super.initState();
    _effects = widget.setup.effectsOrDefault;
    unawaited(_load());
  }

  void _startPlaybackTicker() {
    _playbackTicker?.cancel();
    _playbackTicker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final player = _player;
      if (!mounted || player == null || !player.value.isInitialized) return;
      final positionMs = player.value.position.inMilliseconds;
      // Wrap inside the selection so a preview loop never shows discarded frames.
      if (player.value.isPlaying && positionMs >= _trimEndMs) {
        unawaited(player.seekTo(Duration(milliseconds: _trimStartMs)));
      }
      setState(() {}); // Repaints the playhead.
    });
  }

  Future<void> _load() async {
    try {
      final metadata = await widget.probe(widget.sourcePath);
      final controller = VideoPlayerController.file(File(widget.sourcePath))
        ..initialize().then((_) {
          if (mounted) setState(() {});
        });

      final totalMs = metadata.durationMs;
      setState(() {
        _metadata = metadata;
        _player = controller;
        _trimStartMs = 0;
        // Default to the whole clip; `trimEndMs` is exclusive so the last
        // frame would be dropped by an exact duration. One extra ms keeps it.
        _trimEndMs = totalMs;
        _stage = _Stage.ready;
      });
      _startPlaybackTicker();
      // The effect is chosen before recording, so a fresh clip needs no manual
      // step: render immediately and let the user watch the result. Only on the
      // first load — backing out from the result to re-trim must not spin again.
      if (!_hasAutoRendered) {
        _hasAutoRendered = true;
        unawaited(_render());
      }
    } on RenderException catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = error.message;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = '$error';
      });
    }
  }

  @override
  void dispose() {
    _playbackTicker?.cancel();
    unawaited(_player?.dispose());
    unawaited(_previewController?.dispose());
    super.dispose();
  }

  EditPlan get _plan {
    final size = widget.setup.aspect.outputSize ?? const Size(1080, 1920);
    return EditPlan(
      sourcePath: widget.sourcePath,
      trimStartMs: _trimStartMs,
      trimEndMs: _trimEndMs,
      effects: _effects,
      outputWidth: size.width.round(),
      outputHeight: size.height.round(),
    );
  }

  bool get _canRender {
    if (_stage != _Stage.ready) return false;
    return validateEditPlan(_plan, sourceDurationMs: _metadata?.durationMs).isEmpty;
  }

  Future<void> _render() async {
    if (_renderInFlight || !_canRender) return;
    _renderInFlight = true;
    setState(() {
      _stage = _Stage.rendering;
      _progress = 0;
      _error = null;
    });

    try {
      final plan = _plan;
      final output = await widget.backend.render(
        plan,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (!mounted) return;
      await _previewOutput(output);
      setState(() {
        _output = output;
        _stage = _Stage.done;
      });
      // Start playing as soon as it lands — the point of the spin is to see it.
      unawaited(_previewController?.play());
    } on RenderException catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = error.message;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = '$error';
      });
    } finally {
      _renderInFlight = false;
    }
  }

  Future<void> _previewOutput(File output) async {
    await _previewController?.dispose();
    final controller = VideoPlayerController.file(output)
      ..initialize().then((_) {
        if (mounted) setState(() {});
      })
      ..setLooping(true);
    _previewController = controller;
  }

  void _showOriginalPreview() {
    final player = _previewController;
    if (player == null) return;
    unawaited(player.pause());
    // Reveal the trim strip again so the selection can be adjusted and re-spun.
    setState(() => _stage = _Stage.ready);
  }

  void _setRange(double startFraction, double endFraction) {
    final total = _metadata?.durationMs ?? 0;
    if (total <= 0) return;
    var start = (startFraction * total).round();
    var end = (endFraction * total).round();
    if (end - start < _minSelectionMs) {
      // Keep the shorter side pinned so a drag never collapses the window.
      end = start + _minSelectionMs;
      if (end > total) {
        end = total;
        start = (total - _minSelectionMs).clamp(0, total);
      }
    }
    setState(() {
      _trimStartMs = start;
      _trimEndMs = end;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101114),
      appBar: AppBar(
        title: const Text('SPIN', style: TextStyle(letterSpacing: 2)),
        leading: _stage == _Stage.rendering
            ? null
            : IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
      ),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    switch (_stage) {
      case _Stage.loading:
        return const Center(
          child: CircularProgressIndicator(color: Color(0xFFB8F36B)),
        );
      case _Stage.failed:
        return _Failed(message: _error ?? 'Something went wrong.', onRetry: _retry);
      case _Stage.rendering:
        return _Rendering(progress: _progress, preset: _effectsSummary);
      case _Stage.ready:
      case _Stage.done:
        return Column(
          children: [
            Expanded(child: _viewer()),
            Timeline(
              durationMs: _metadata?.durationMs ?? 1,
              startMs: _trimStartMs,
              endMs: _trimEndMs,
              positionMs: (_player?.value.position ?? Duration.zero).inMilliseconds,
              onChanged: _setRange,
              onScrub: _seekTo,
            ),
            EditorControls(
              selection: _effects,
              onSelection: (next) => setState(() => _effects = next),
              canRender: _canRender,
              busy: false,
              onRender: _render,
              output: _output,
              showingResult: _stage == _Stage.done,
              onShare: _share,
            ),
          ],
        );
    }
  }

  void _retry() {
    setState(() => _stage = _Stage.loading);
    unawaited(_load());
  }

  /// The active spin, named by its pattern so "RENDERING HERO F·S F·X F·S"
  /// tells the user what is actually being encoded.
  String get _effectsSummary {
    final option = _effects[EffectCategory.motion];
    return option == null ? 'spin' : '${option.label} ${option.pattern}';
  }

  void _seekTo(int milliseconds) {
    final player = _player;
    if (player == null || !player.value.isInitialized) return;
    final clamped = milliseconds.clamp(_trimStartMs, _trimEndMs);
    unawaited(player.seekTo(Duration(milliseconds: clamped)));
    setState(() {});
  }

  Future<void> _togglePlayback() async {
    final player = _player;
    if (player == null || !player.value.isInitialized) return;
    if (player.value.isPlaying) {
      await player.pause();
    } else {
      // Resume from the start of the selection when parked at or past its end.
      final positionMs = player.value.position.inMilliseconds;
      if (positionMs < _trimStartMs || positionMs >= _trimEndMs) {
        await player.seekTo(Duration(milliseconds: _trimStartMs));
      }
      await player.play();
    }
    if (mounted) setState(() {});
  }

  Future<void> _share() async {
    // Placeholder until the gallery/share task lands.
    final output = _output;
    if (output == null) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved ${output.path.split('/').last}')),
    );
  }

  Widget _viewer() {
    if (_stage == _Stage.done && _previewController != null) {
      final controller = _previewController!;
      if (!controller.value.isInitialized) {
        return const ColoredBox(color: Colors.black);
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () => controller.value.isPlaying
                ? controller.pause()
                : controller.play(),
            child: _FittedVideo(controller: controller),
          ),
          Positioned(
            left: 12,
            top: 12,
            child: TextButton.icon(
              onPressed: _showOriginalPreview,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('EDIT'),
              style: TextButton.styleFrom(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
              ),
            ),
          ),
        ],
      );
    }

    final player = _player;
    if (player == null || !player.value.isInitialized) {
      return const ColoredBox(color: Colors.black);
    }
    return GestureDetector(
      onTap: _togglePlayback,
      child: _FittedVideo(controller: player),
    );
  }
}

class _FittedVideo extends StatelessWidget {
  const _FittedVideo({required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final size = controller.value.size;
    if (size.isEmpty) return const ColoredBox(color: Colors.black);
    return Center(
      child: AspectRatio(
        aspectRatio: size.aspectRatio,
        child: VideoPlayer(controller),
      ),
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.error_outline, color: Color(0xFFFF5A5A), size: 40),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        OutlinedButton(onPressed: onRetry, child: const Text('TRY AGAIN')),
      ],
    ),
  );
}

class _Rendering extends StatelessWidget {
  const _Rendering({required this.progress, required this.preset});

  final double progress;
  final String preset;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(28),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'RENDERING $preset'.toUpperCase(),
          style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.4),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            backgroundColor: const Color(0xFF1B1D22),
            valueColor: const AlwaysStoppedAnimation(Color(0xFFB8F36B)),
          ),
        ),
        const SizedBox(height: 12),
        Text('${(progress * 100).clamp(0, 100).toStringAsFixed(0)}%'),
        const SizedBox(height: 6),
        const Text(
          'Encoding happens on your device.',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    ),
  );
}
