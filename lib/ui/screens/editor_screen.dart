import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../capture/capture_setup.dart';
import '../../edit_plan/clip_metadata.dart';
import '../../edit_plan/edit_plan.dart';
import '../../edit_plan/edit_plan_validation.dart';
import '../../edit_plan/effects.dart';
import '../../edit_plan/motion_sequence.dart';
import '../../edit_plan/style.dart';
import '../../render/ffmpeg_render_backend.dart';
import '../../render/render_backend.dart';
import '../../native/spin_native.dart';
import '../../session/delivery_panel.dart';
import '../../session/session.dart';
import '../../session/video_delivery.dart';
import '../../storage/display_path.dart';
import '../widgets/editor_controls.dart';
import '../widgets/motion_sequence_sheet.dart';
import '../widgets/style_panel.dart' show OverlayLayer;
import '../widgets/timeline.dart';
import '../theme/spin_theme.dart';

/// Opens the editor for one captured clip and returns the rendered file,
/// or null if the user backed out before a render completed.
Future<File?> openEditor(
  BuildContext context, {
  required String clipPath,
  required CaptureSetup setup,
  SessionStore? store,
  String? sessionId,
  EditPlan? initialPlan,
  String? existingOutputPath,
}) => Navigator.of(context).push<File>(
  MaterialPageRoute(
    builder: (_) => EditorScreen(
      sourcePath: clipPath,
      setup: setup,
      store: store,
      sessionId: sessionId,
      initialPlan: initialPlan,
      existingOutputPath: existingOutputPath,
    ),
  ),
);

enum _Stage { loading, ready, rendering, done, failed }

/// Stands in for a session store when the editor is opened without one, so the
/// delivery panel still rebuilds on the paths that do have a store.
final Listenable _noopListenable = ValueNotifier<bool>(false);

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.sourcePath,
    required this.setup,
    this.backend = const FfmpegRenderBackend(),
    this.probe = probeClip,
    this.store,
    this.sessionId,
    this.initialPlan,
    this.existingOutputPath,
  });

  final String sourcePath;
  final RenderBackend backend;

  /// Shape, length, song, border and default effect settled at event setup, so
  /// a fresh clip renders without another tap.
  final CaptureSetup setup;

  /// Injectable so tests can supply metadata without a codec on disk.
  final Future<ClipMetadata> Function(String path) probe;

  /// Set when the clip belongs to a guest, which is what makes a finished spin
  /// deliverable rather than merely viewable.
  final SessionStore? store;
  final String? sessionId;

  /// Reopens the exact trim, motion and event styling of an earlier render.
  final EditPlan? initialPlan;

  /// A saved finished file to play while its original source is edited.
  final String? existingOutputPath;

  /// Test seam: when set, a trim drag changes the selection without making the
  /// finished spin stale, so a test can inspect the source preview mid-edit.
  static bool suppressTrimRerender = false;

  @override
  State<EditorScreen> createState() => _EditorState();
}

class _EditorState extends State<EditorScreen> {
  static const int _minSelectionMs = 200;

  VideoPlayerController? _player;
  ClipMetadata? _metadata;
  _Stage _stage = _Stage.loading;
  String? _error;

  int _trimStartMs = 0;
  int _trimEndMs = 0;
  late EffectSelection _effects;

  /// The authored routine, when the guard built one. Null means the quick-pick
  /// effect applies; a non-null sequence overrides it in the renderer.
  MotionSequence? _sequence;

  final List<_EditorSnapshot> _history = [];
  int _historyIndex = -1;

  AudioTrack? get _music => widget.initialPlan != null
      ? widget.initialPlan!.music
      : widget.setup.music;
  FrameStyle get _frame => widget.initialPlan != null
      ? widget.initialPlan!.frame
      : widget.setup.frame;
  OverlayStyle get _overlay => widget.initialPlan != null
      ? widget.initialPlan!.overlay
      : widget.setup.overlay;

  double _progress = 0;
  File? _output;
  VideoPlayerController? _previewController;

  /// The finished spin plays silently by default so the booth's background
  /// music is never interrupted. The speaker button on the preview unmutes it.
  bool _previewMuted = true;

  /// Ticks so the playhead repaints and so playback wraps at the trim end
  /// instead of running into discarded footage.
  Timer? _playbackTicker;

  /// Monotonic id of the newest started encode. A render that finishes out of
  /// order checks its token before touching the screen, so an old result can
  /// never overwrite a newer one.
  int _renderToken = 0;

  /// Guards against two encodes racing on the same output file when a render is
  /// already running (auto-render on open plus an impatient RENDER SPIN tap).
  bool _renderInFlight = false;
  bool _shareInFlight = false;

  /// The plan behind the newest finished render, so staleness can be judged by
  /// content: re-entering the trim stage with the same selection must not spin
  /// again, but any edit that changes what would be encoded makes it stale.
  String? _renderedPlanKey;

  @override
  void initState() {
    super.initState();
    _effects = widget.initialPlan?.effects ?? widget.setup.effectsOrDefault;
    // A re-opened render keeps its own routine. A fresh clip inherits the
    // event's authored one, if the booth built one.
    _sequence = widget.initialPlan?.sequence ?? widget.setup.sequence;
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
      // A retry re-enters here; release the previous player first so it is not
      // leaked behind the new one.
      final stale = _player;
      if (stale != null) unawaited(stale.dispose());
      final controller = VideoPlayerController.file(
        File(widget.sourcePath),
        // Mix with, never seize, whatever music is already playing.
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      )..initialize().then((_) {
          if (mounted) setState(() {});
        });

      final totalMs = metadata.durationMs;
      final initial = widget.initialPlan;
      setState(() {
        _metadata = metadata;
        _player = controller;
        if (initial == null) {
          _trimStartMs = 0;
          // Default to the whole clip; `trimEndMs` is exclusive so the last
          // frame would be dropped by an exact duration. One extra ms keeps it.
          _trimEndMs = totalMs;
        } else {
          _trimEndMs = initial.trimEndMs.clamp(0, totalMs).toInt();
          _trimStartMs = initial.trimStartMs.clamp(0, _trimEndMs).toInt();
        }
        final existing = widget.existingOutputPath;
        if (initial != null && existing != null) {
          _output = File(existing);
          _stage = _Stage.done;
          _renderedPlanKey = _planKey(initial);
        } else {
          _stage = _Stage.ready;
        }
      });
      _history
        ..clear()
        ..add(_snapshot());
      _historyIndex = 0;
      _startPlaybackTicker();
      _readSongLength();
      if (_output != null) {
        unawaited(_previewOutput(_output!));
      } else {
        // The effect is chosen before recording, so a fresh clip needs no manual
        // step: render immediately and let the user watch the result. A later
        // change (trim or spin) makes the plan new again — see
        // [_autoRenderIfStale].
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
    final initial = widget.initialPlan;
    final size = initial == null
        ? (widget.setup.aspect.outputSizeAt(_renderLongEdge) ??
              _fallbackOutputSize)
        : _capToRenderEdge(
            Size(initial.outputWidth.toDouble(), initial.outputHeight.toDouble()),
          );
    return EditPlan(
      sourcePath: widget.sourcePath,
      trimStartMs: _trimStartMs,
      trimEndMs: _trimEndMs,
      effects: _effects,
      outputWidth: size.width.round(),
      outputHeight: size.height.round(),
      music: _music,
      frame: _frame,
      overlay: _overlay,
      sequence: _sequence,
    );
  }

  /// The longer edge the render is sized to, chosen once from the device's
  /// RAM. A 4 GB phone (the booth's target) gets 720p: the reverse buffer and
  /// x264's frame pools then fit beside a music app that is playing over
  /// Bluetooth, and the encode runs roughly twice as fast. Larger phones keep
  /// the 1080p output. Read once — /proc/meminfo never changes at runtime.
  static final int _renderLongEdge = _detectRenderLongEdge();

  static int _detectRenderLongEdge() {
    if (!Platform.isAndroid) return 1920;
    try {
      final meminfo = File('/proc/meminfo').readAsStringSync();
      final kb = int.tryParse(
        RegExp(r'MemTotal:\s*(\d+)').firstMatch(meminfo)?.group(1) ?? '',
      );
      if (kb != null && kb <= 4 * 1024 * 1024) return 1280;
    } on FileSystemException {
      // No readable meminfo: fall through to the HD default.
    }
    return 1920;
  }

  /// The output shape when the preset does not crop (the FREE shape keeps the
  /// sensor framing), matching the render resolution chosen above.
  Size get _fallbackOutputSize =>
      _renderLongEdge >= 1920 ? const Size(1080, 1920) : const Size(720, 1280);

  /// Scales a saved plan's output down to [FfmpegRenderBackend]'s safe long
  /// edge on this device. An older clip may have been planned at 1080p; on a
  /// low-RAM phone re-rendering it at that size would spike memory again, so
  /// the long edge is capped while the aspect is preserved.
  static Size _capToRenderEdge(Size size) {
    final longEdge = math.max(size.width, size.height);
    if (longEdge <= _renderLongEdge) return size;
    final scale = _renderLongEdge / longEdge;
    double even(double value) {
      final rounded = value.round();
      return (rounded - (rounded % 2)).toDouble();
    }

    return Size(even(size.width * scale), even(size.height * scale));
  }

  bool get _canRender {
    // The controls stay live while a finished spin is on screen, so an edit
    // made there must be renderable too.
    if (_stage != _Stage.ready && _stage != _Stage.done) return false;
    return _planErrors().isEmpty;
  }

  /// Why the current plan cannot be rendered, or empty when it can.
  List<String> _planErrors() => validateEditPlan(
    _plan,
    sourceDurationMs: _metadata?.durationMs,
    // An event song's length is only known once its probe has landed; until
    // then the window cannot be checked, so it is not treated as an error.
    musicDurationMs: _knownSongLength,
  );

  int? get _knownSongLength =>
      _music == null ? null : _songLengths[_music!.sourcePath];

  /// Reads the event song's length once per path for the whole run. A party
  /// reuses one song across every guest, so probing per clip would repeat the
  /// same FFprobe.
  void _readSongLength() {
    final path = _music?.sourcePath;
    if (path == null || _songLengths.containsKey(path)) return;
    unawaited(
      probeAudioDuration(path).then((durationMs) {
        if (!mounted) return;
        // A failed probe reports 0. Caching that would make every music window
        // look longer than the "song" and block rendering for the whole run, so
        // only a real length is remembered.
        if (durationMs > 0) _songLengths[path] = durationMs;
        // A window that could not be checked before may now be invalid.
        setState(() {});
      }),
    );
  }

  static final Map<String, int> _songLengths = {};

  Future<void> _render() async {
    if (_renderInFlight) return;
    if (!_canRender) {
      // Say why instead of silently doing nothing: a blocked render used to
      // look exactly like a button that did not work.
      if (_stage == _Stage.ready || _stage == _Stage.done) {
        final errors = _planErrors();
        if (errors.isNotEmpty && mounted) {
          setState(() {
            _stage = _Stage.failed;
            _error = errors.join('\n');
          });
        }
      }
      return;
    }
    _renderInFlight = true;
    final token = ++_renderToken;
    setState(() {
      _stage = _Stage.rendering;
      _progress = 0;
      _error = null;
    });

    try {
      final plan = _plan;
      // FFmpeg and the preview players draw from the same small memory pool on
      // a low-RAM phone. The progress screen replaces both viewers for the
      // duration, so hand the finished-spin decoder back before the encoder
      // allocates and park the source player. `_previewOutput` rebuilds the
      // result afterwards; a failed render recovers through `_load`.
      final finished = _previewController;
      _previewController = null;
      if (finished != null) unawaited(finished.dispose());
      unawaited(_player?.pause());
      // A render can outlast the screen timeout, and a display that sleeps
      // throttles the CPU and can suspend the process mid-encode. Hold the
      // screen awake for the duration; the finally block always releases it.
      // Fire-and-forget: a platform channel that never answers must not delay
      // the render itself.
      unawaited(SpinNative.setKeepScreenOn(true));
      final output = await widget.backend.render(
        plan,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (!mounted) return;
      // A newer encode superseded this one while it was running; its result
      // already owns the screen, so this stale output must not overwrite it.

      // Show the result the moment the encode lands. Swapping the preview is
      // teardown of the old player plus setup of the new one — it must never
      // sit between "finished" and "visible", or a slow codec leaves the user
      // staring at a progress bar over a video that is already done.
      setState(() {
        _output = output;
        _stage = _Stage.done;
      });
      _renderedPlanKey = _planKey(plan);
      unawaited(_previewOutput(output));
      _fileRender(output, plan);
    } on RenderException catch (error) {
      if (!mounted) return;
      if (token != _renderToken) return;
      setState(() {
        _stage = _Stage.failed;
        _error = error.message;
      });
    } on Object catch (error) {
      if (!mounted) return;
      if (token != _renderToken) return;
      setState(() {
        _stage = _Stage.failed;
        _error = '$error';
      });
    } finally {
      unawaited(SpinNative.setKeepScreenOn(false));
      _renderInFlight = false;
    }
  }

  /// What makes a spin worth re-encoding: everything the backend would read.
  static String _planKey(EditPlan plan) => jsonEncode(plan.toJson());

  /// Renders without a tap whenever the finished spin no longer matches what
  /// the controls describe — a fresh clip, or any edit made since the last
  /// result. Silent by design: the booth user expects to see their spin.
  void _autoRenderIfStale() {
    if (_renderInFlight || _isDraggingTrim) return;
    // The first spin is automatic because nothing has been rendered yet. After
    // that, any change to what the backend would read earns a new render —
    // including one made while the previous result is still on screen, since
    // the controls stay live there.
    if (_stage == _Stage.ready || _stage == _Stage.done) {
      if (_renderedPlanKey != _planKey(_plan)) unawaited(_render());
    }
  }

  /// Bumped by every edit while a result is on screen. The staleness check
  /// runs after each frame, so it only encodes once the gesture that caused
  /// the changes has actually stopped.
  int _staleCheckToken = 0;

  /// Checks for a stale finished spin after the current frame, so every edit
  /// path — including ones that only mark state dirty — is covered without
  /// each call site having to remember it.
  void _scheduleStalenessCheck() {
    _staleCheckToken++;
    final token = _staleCheckToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _staleCheckToken) return;
      if (_stage == _Stage.ready || _stage == _Stage.done) _autoRenderIfStale();
    });
  }

  /// Swaps the result viewer onto [output] without waiting on anything.
  ///
  /// The old player's teardown is a platform round trip whose reply may lag a
  /// beat behind the next finished render. Nothing here awaits, so the newest
  /// result always wins the preview slot as soon as it lands.
  Future<void> _previewOutput(File output) async {
    _previewMuted = true;
    final controller = VideoPlayerController.file(
      output,
      // Mixing keeps the booth's Bluetooth music alive: this player never
      // asks for audio focus, so it can never pause another app.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    final previous = _previewController;
    _previewController = controller;
    if (previous != null) unawaited(previous.dispose());
    await controller.initialize();
    if (!mounted || !identical(controller, _previewController)) {
      // A newer preview owns the slot; this one never made it to screen.
      unawaited(controller.dispose());
      return;
    }
    // Silent by default, then the surface is ready to show.
    await controller.setVolume(_previewMuted ? 0 : 1);
    await controller.setLooping(true);
    setState(() {});
    // Start playing as soon as it lands — the point of the spin is to see it.
    unawaited(controller.play());
  }

  /// Unmutes the finished-spin preview on demand. Because the player mixes
  /// with other audio instead of taking focus, this never pauses the music the
  /// booth is already playing.
  void _togglePreviewMute() {
    final controller = _previewController;
    setState(() => _previewMuted = !_previewMuted);
    unawaited(controller?.setVolume(_previewMuted ? 0 : 1));
  }

  /// Records the finished spin against its session and labels it with the
  /// effect used, so the gallery can show what each guest actually got.
  void _fileRender(File output, EditPlan plan) {
    final store = widget.store;
    final id = widget.sessionId;
    if (store == null || id == null) return;
    store.addRender(id, output.path, plan: plan);
    store.update(id, (s) => s.copyWith(effectLabel: _effectsSummary));
  }

  List<EffectOption> get _effectCatalogue {
    final options = <EffectOption>[
      ...kDefaultEffectCatalog,
      ...widget.setup.motionTemplates.map((template) => template.option),
    ];
    final active = _effects[EffectCategory.motion];
    if (active == null) return options;
    final index = options.indexWhere((option) => option.id == active.id);
    if (index < 0) {
      options.add(active);
    } else {
      // A reopened plan owns its original passes, even if the event's template
      // with the same id has since been edited or deleted.
      options[index] = active;
    }
    return options;
  }

  /// Names the inherited look so it is obvious nothing was forgotten here — the
  /// song and border were chosen once, at event setup.
  String get _eventLabel {
    final parts = [
      _music == null ? 'No music' : displayName(_music!.sourcePath),
      _frame.isNone ? 'No frame' : _frame.label,
      _overlay.isNone ? 'No logo' : displayName(_overlay.sourcePath),
      widget.setup.aspect.label,
    ];
    return 'From the event: ${parts.join(' · ')}';
  }

  void _showOriginalPreview() {
    final player = _previewController;
    if (player == null) return;
    unawaited(player.pause());
    // Reveal the trim strip again so the selection can be adjusted and re-spun.
    setState(() {
      _stage = _Stage.ready;
    });
  }

  _EditorSnapshot _snapshot() => _EditorSnapshot(
    startMs: _trimStartMs,
    endMs: _trimEndMs,
    effects: _effects,
    sequence: _sequence,
  );

  void _rememberEdit() {
    final next = _snapshot();
    final current = _historyIndex >= 0 ? _history[_historyIndex] : null;
    if (current?.startMs == next.startMs &&
        current?.endMs == next.endMs &&
        current?.effects == next.effects &&
        current?.sequence == next.sequence) {
      return;
    }
    _history.removeRange(_historyIndex + 1, _history.length);
    _history.add(next);
    if (_history.length > 50) _history.removeAt(0);
    _historyIndex = _history.length - 1;
  }

  void _undo() {
    if (_historyIndex <= 0) return;
    setState(() {
      _historyIndex--;
      _restore(_history[_historyIndex]);
    });
    _scheduleStalenessCheck();
  }

  void _redo() {
    if (_historyIndex >= _history.length - 1) return;
    setState(() {
      _historyIndex++;
      _restore(_history[_historyIndex]);
    });
    _scheduleStalenessCheck();
  }

  void _restore(_EditorSnapshot snapshot) {
    _trimStartMs = snapshot.startMs;
    _trimEndMs = snapshot.endMs;
    _effects = snapshot.effects;
    _sequence = snapshot.sequence;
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
      // A drag fires continuously; the spin is re-made when it stops, not for
      // every intermediate selection.
      _isDraggingTrim = true;
    });
  }

  /// True while a trim handle is under a finger. Suppresses the auto-render so
  /// one drag does not start an encode per frame.
  bool _isDraggingTrim = false;

  /// Called when a trim gesture ends: the final selection is now an edit, so
  /// the finished spin becomes stale.
  void _endTrimDrag() {
    if (!_isDraggingTrim) return;
    _isDraggingTrim = false;
    setState(_rememberEdit);
    if (EditorScreen.suppressTrimRerender || _output == null) return;
    _scheduleStalenessCheck();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SpinColors.ink,
      appBar: AppBar(
        title: const Text('SPIN', style: TextStyle(letterSpacing: 2)),
        leading: _stage == _Stage.rendering
            ? null
            : IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
        actions: _stage == _Stage.rendering
            ? null
            : [
                IconButton(
                  tooltip: 'Undo edit',
                  icon: const Icon(Icons.undo),
                  onPressed: _historyIndex > 0 ? _undo : null,
                ),
                IconButton(
                  tooltip: 'Redo edit',
                  icon: const Icon(Icons.redo),
                  onPressed: _historyIndex < _history.length - 1 ? _redo : null,
                ),
              ],
      ),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    switch (_stage) {
      case _Stage.loading:
        return const Center(
          child: CircularProgressIndicator(color: SpinColors.lime),
        );
      case _Stage.failed:
        return _Failed(
          message: _error ?? 'Something went wrong.',
          onRetry: _retry,
        );
      case _Stage.rendering:
        return _Rendering(progress: _progress, preset: _effectsSummary);
      case _Stage.ready:
      case _Stage.done:
        return ListenableBuilder(
          listenable: widget.store ?? _noopListenable,
          builder: (context, _) => Column(
            children: [
              Expanded(child: _viewer()),
              Timeline(
                durationMs: _metadata?.durationMs ?? 1,
                startMs: _trimStartMs,
                endMs: _trimEndMs,
                positionMs:
                    (_player?.value.position ?? Duration.zero).inMilliseconds,
                onChanged: _setRange,
                onScrub: _seekTo,
                onDragEnd: _endTrimDrag,
              ),
              // Expanded, not bare: EditorControls scrolls, and a
              // SingleChildScrollView only helps when the flex gives it a
              // bounded height. Left unconstrained it grows to its content and
              // the row below pushes this Column past the screen instead.
              Expanded(
                child: EditorControls(
                  selection: _effects,
                  onSelection: (next) {
                    if (next == _effects) return;
                    setState(() {
                      _effects = next;
                      // A quick pick replaces the authored routine: two sources
                      // of motion would fight, and tapping a chip is the more
                      // explicit gesture.
                      _sequence = null;
                      _rememberEdit();
                    });
                    _scheduleStalenessCheck();
                  },
                  canRender: _canRender,
                  busy: false,
                  onRender: _render,
                  output: _output,
                  showingResult: _stage == _Stage.done,
                  onShare: _share,
                  eventLabel: _eventLabel,
                  sequence: _sequence,
                  onEditSequence: _openSequenceSheet,
                  catalogue: _effectCatalogue,
                ),
              ),
              if (_stage == _Stage.done && _output != null)
                DeliveryPanel(
                  video: _output!,
                  session: _session,
                  title: 'spincut_${DateTime.now().millisecondsSinceEpoch}',
                  onDelivered: (result) {
                    final store = widget.store;
                    final id = widget.sessionId;
                    final output = _output;
                    if (store == null || id == null || output == null) return;
                    store.recordDelivery(id, output.path, result);
                  },
                ),
            ],
          ),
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
    final sequence = _sequence;
    if (sequence != null) return sequence.summary;
    final option = _effects[EffectCategory.motion];
    return option == null ? 'spin' : '${option.label} ${option.pattern}';
  }

  /// Opens the Dynamic Motion Sequence builder and adopts whatever it returns.
  Future<void> _openSequenceSheet() async {
    final availableMs = math.max(0, _trimEndMs - _trimStartMs);
    final result = await showMotionSequenceSheet(
      context,
      initial: _sequence,
      availableMs: availableMs,
      fps: _metadata?.fps ?? 30,
      presets: widget.setup.sequencePresets,
    );
    if (!mounted || result == null || result == _sequence) return;
    setState(() {
      _sequence = result;
      _rememberEdit();
    });
    _scheduleStalenessCheck();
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
    if (player == null || !player.value.isInitialized) {
      return;
    }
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
    if (_shareInFlight) return;
    final output = _output;
    if (output == null) return;
    _shareInFlight = true;
    try {
      final result = await const VideoDelivery().deliver(
        video: output,
        phone: _session?.phone ?? '',
        title: 'spincut_${DateTime.now().millisecondsSinceEpoch}',
      );
      final store = widget.store;
      final id = widget.sessionId;
      if (store != null && id != null) {
        store.recordDelivery(id, output.path, result);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(deliveryMessage(result))));
    } finally {
      _shareInFlight = false;
    }
  }

  /// Null until the store has resolved it, which is why reads go through a
  /// listener rather than a cached field.
  SpinSession? get _session {
    final store = widget.store;
    final id = widget.sessionId;
    if (store == null || id == null) return null;
    return store.recentFirst.where((s) => s.id == id).firstOrNull;
  }

  /// Wraps footage in the chosen border so what is on screen matches what the
  /// encoder writes out. The renderer pads the pixels themselves; this paints
  /// the same border over the preview for the same look before saving.
  Widget _framed(Widget footage) {
    if (_frame.isNone) return footage;
    final shortEdge = MediaQuery.sizeOf(context).shortestSide;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _frame.color,
        border: Border.all(
          // A fraction of the shorter edge, matching the renderer's ratio.
          width: (shortEdge * _frame.thicknessRatio).clamp(2.0, 48.0),
          color: _frame.color,
        ),
      ),
      child: footage,
    );
  }

  /// Lays tonight's logo where the encoder will put it. Shares its maths with
  /// the setup sheet's placement preview — see [OverlayLayer].
  Widget _overlaid(Widget footage) =>
      OverlayLayer(overlay: _overlay, footage: footage);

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
          Positioned(
            right: 12,
            top: 12,
            child: IconButton(
              tooltip: _previewMuted ? 'Hear this spin' : 'Mute preview',
              onPressed: _togglePreviewMute,
              icon: Icon(
                _previewMuted ? Icons.volume_off : Icons.volume_up,
                color: Colors.white,
              ),
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
            ),
          ),
        ],
      );
    }

    final player = _player;
    if (player == null || !player.value.isInitialized) {
      return const ColoredBox(color: Colors.black);
    }
    return _framed(
      _overlaid(
        GestureDetector(
          onTap: _togglePlayback,
          child: _FittedVideo(controller: player),
        ),
      ),
    );
  }
}

class _EditorSnapshot {
  const _EditorSnapshot({
    required this.startMs,
    required this.endMs,
    required this.effects,
    required this.sequence,
  });

  final int startMs;
  final int endMs;
  final EffectSelection effects;
  final MotionSequence? sequence;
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
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            backgroundColor: SpinColors.surfaceAlt,
            valueColor: const AlwaysStoppedAnimation(SpinColors.lime),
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
