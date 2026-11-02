import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../storage/clip_storage.dart';
import 'capture_service.dart';
import 'capture_setup.dart';
import 'aspect_preset.dart';

/// Opens the viewfinder for one clip shaped by [setup], or null if the user
/// backed out.
///
/// The spin itself is not applied here — the editor turns this into an
/// [EditPlan] and renders it.
Future<CaptureResult?> openRecorder(BuildContext context, CaptureSetup setup) =>
    Navigator.of(context).push<CaptureResult>(
      MaterialPageRoute(builder: (_) => CaptureScreen(setup: setup)),
    );

/// One finished recording plus the framing and effects chosen before it.
class CaptureResult {
  const CaptureResult({
    required this.clipPath,
    required this.setup,
  });

  final String clipPath;
  final CaptureSetup setup;
}

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key, required this.setup});

  /// Camera, shape, length and effects, all settled before the sensor opens.
  final CaptureSetup setup;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

enum _Phase { requestingPermission, blocked, selectingCamera, ready, recording, saving }

class _CaptureScreenState extends State<CaptureScreen>
    with WidgetsBindingObserver {
  static const Duration _maxDuration = Duration(seconds: 15);
  static const Duration _minDuration = Duration(milliseconds: 400);

  final CaptureService _service = const CaptureService();

  _Phase _phase = _Phase.requestingPermission;
  String? _blockedMessage;
  bool _canOpenSettings = false;

  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  CameraController? _controller;
  RecordingSession? _session;
  CaptureOpenException? _openError;

  /// Requested sensor quality, seeded from the setup sheet. The device may
  /// settle lower; nothing here changes it, so it is read once.
  late final ResolutionPreset _quality = widget.setup.quality;

  /// Share shape drawn as crop guides and carried into the render output.
  AspectPreset get _aspect => widget.setup.aspect;

  /// Length to stop at, capped by the product limit. Null means "until I tap".
  Duration get _autoStopAt {
    final target = widget.setup.targetSeconds;
    if (target == null) return _maxDuration;
    return Duration(seconds: target < _maxDuration.inSeconds ? target : _maxDuration.inSeconds);
  }

  /// Ticks the on-screen timer; separate from the session's stopwatch so a
  /// rebuild never depends on the recorder's internal clock.
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _requestAccess();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    final controller = _controller;
    if (controller != null) {
      unawaited(_service.disposeQuietly(controller));
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android releases the camera from other apps and from ours when backgrounded.
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (state == AppLifecycleState.inactive && (_session?.isRecording ?? false)) {
      unawaited(_stopAndSave());
    } else if (state == AppLifecycleState.resumed && _phase == _Phase.ready) {
      _openSelectedCamera();
    }
  }

  Future<void> _requestAccess() async {
    final issue = await _service.ensurePermissions(
      withAudio: kRecordWithAudio,
    );

    if (!mounted) return;

    if (issue != null) {
      setState(() {
        _phase = _Phase.blocked;
        _blockedMessage = issue.message;
        _canOpenSettings = issue.opensSettings;
      });
      return;
    }

    _cameras = await _listCameras();

    if (!mounted) return;

    if (_cameras.isEmpty) {
      setState(() {
        _phase = _Phase.blocked;
        _blockedMessage = 'No camera found on this device.';
        _canOpenSettings = false;
      });
      return;
    }

    setState(() => _phase = _Phase.selectingCamera);
    _cameraIndex = _preferredCameraIndex(
      _cameras,
      frontPreferred: widget.setup.preferFrontCamera,
    );
    await _openSelectedCamera();
  }

  /// Front camera by default: SpinCut clips are almost always shot selfie-style.
  /// Falls back to whatever is first when the chosen lens is not fitted.
  static int _preferredCameraIndex(
    List<CameraDescription> cameras, {
    required bool frontPreferred,
  }) {
    final wanted =
        frontPreferred ? CameraLensDirection.front : CameraLensDirection.back;
    for (var i = 0; i < cameras.length; i++) {
      if (cameras[i].lensDirection == wanted) return i;
    }
    return 0;
  }

  static Future<List<CameraDescription>> _listCameras() async {
    try {
      return await availableCameras();
    } on CameraException catch (_) {
      return const [];
    }
  }

  Future<void> _openSelectedCamera() async {
    if (_cameras.isEmpty) return;

    setState(() {
      _phase = _Phase.selectingCamera;
      _openError = null;
    });

    final previous = _controller;
    if (previous != null) {
      await _service.disposeQuietly(previous);
      if (!mounted) return;
    }

    try {
      final controller = await _service.openCamera(
        _cameras[_cameraIndex],
        preset: _quality,
      );
      if (!mounted) {
        await _service.disposeQuietly(controller);
        return;
      }
      setState(() {
        _controller = controller;
        _phase = _Phase.ready;
      });
    } on CaptureOpenException catch (error) {
      if (!mounted) return;
      setState(() {
        _controller = null;
        _openError = error;
        _phase = _Phase.blocked;
        _blockedMessage = 'The camera could not start. Close other camera apps and retry.';
      });
    }
  }

  Future<void> _startRecording() async {
    final controller = _controller;
    if (controller == null || _phase != _Phase.ready) return;

    final session = RecordingSession(controller);
    try {
      await session.start();
    } on CameraException catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Recording failed to start.')),
      );
      return;
    }

    if (!mounted) return;

    setState(() {
      _session = session;
      _phase = _Phase.recording;
    });

    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      if (session.elapsed >= _autoStopAt) {
        unawaited(_stopAndSave());
        return;
      }
      setState(() {}); // Repaints the elapsed readout.
    });
  }

  Future<void> _stopAndSave() async {
    final session = _session;
    final controller = _controller;
    _ticker?.cancel();
    _ticker = null;

    if (session == null || controller == null) return;

    if (session.elapsed < _minDuration) {
      // Discard rather than hand back a clip too short to trim anything from.
      try {
        await session.finish(await _scratchPath());
      } on Object catch (_) {
        // Already too short to be useful; cleanup failure is not worth a toast.
      }
      if (!mounted) return;
      setState(() {
        _session = null;
        _phase = _Phase.ready;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Hold the shutter a little longer.')),
      );
      return;
    }

    setState(() => _phase = _Phase.saving);

    try {
      final outputPath = await _scratchPath();
      final clip = await session.finish(outputPath);
      if (!mounted) return;
      Navigator.of(context).pop(
        CaptureResult(clipPath: clip.file.path, setup: widget.setup),
      );
    } on Object catch (_) {
      if (!mounted) return;
      setState(() {
        _session = null;
        _phase = _Phase.ready;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That recording could not be saved.')),
      );
    }
  }

  Future<String> _scratchPath() async {
    final directory = await ClipStorage.clipsPath();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    return '$directory${Platform.pathSeparator}spincut_$stamp.mp4';
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _phase == _Phase.recording) return;
    setState(() => _cameraIndex = (_cameraIndex + 1) % _cameras.length);
    await _openSelectedCamera();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(child: _buildBody()),
    );
  }

  Widget _buildBody() {
    return switch (_phase) {
      _Phase.requestingPermission || _Phase.selectingCamera => _Busy(),
      _Phase.blocked => _Blocked(
        message: _blockedMessage ?? 'Camera unavailable.',
        showRetry: _openError != null || _cameras.isNotEmpty,
        showSettings: _canOpenSettings,
        onRetry: () {
          if (_openError != null) {
            _openSelectedCamera();
          } else {
            _requestAccess();
          }
        },
      ),
      _Phase.ready || _Phase.recording || _Phase.saving => _preview(),
    };
  }

  Widget _preview() {
    final controller = _controller;
    if (controller == null) return _Busy();

    final recording = _phase == _Phase.recording;
    final elapsed = _session?.elapsed ?? Duration.zero;

    return Stack(
      fit: StackFit.expand,
      children: [
        _PreviewSurface(controller: controller, aspect: _aspect),
        Positioned(
          top: 8,
          left: 8,
          child: _CloseButton(enabled: !recording),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: recording
              ? _RecordingBadge(elapsed: elapsed, limit: _autoStopAt)
              : _IconAction(
                  icon: Icons.cameraswitch_outlined,
                  tooltip: _cameras.length > 1 ? 'Switch camera' : 'One camera available',
                  onPressed: _cameras.length > 1 ? _switchCamera : null,
                ),
        ),
        if (!recording)
          Positioned(
            top: 56,
            left: 0,
            right: 0,
            child: Center(
              child: _SetupBadge(setup: widget.setup),
            ),
          ),
        Positioned(
          bottom: 28,
          left: 0,
          right: 0,
          child: _Shutter(
            recording: recording,
            busy: _phase == _Phase.saving,
            remaining: _autoStopAt - elapsed,
            onPressed: recording ? _stopAndSave : _startRecording,
          ),
        ),
      ],
    );
  }
}

/// Shows the whole camera frame, letterboxed to fit.
///
/// The CameraX backend reports [CameraController.previewSize] in raw sensor
/// coordinates — landscape on every phone camera — so it is transposed here to
/// portrait. A portrait 16:9 preview is wider than this device's 1080x2408
/// screen, so fitting the width leaves bars above and below rather than
/// cropping the frame away.
class _PreviewSurface extends StatelessWidget {
  const _PreviewSurface({required this.controller, required this.aspect});

  final CameraController controller;
  final AspectPreset aspect;

  @override
  Widget build(BuildContext context) {
    final size = controller.value.previewSize;
    if (size == null || size.width <= 0 || size.height <= 0) {
      return const ColoredBox(color: Colors.black);
    }

    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          FittedBox(
            // fitWidth keeps the whole frame visible; a 16:9 preview on this
            // 1080x2408 screen therefore bars top and bottom. Switch to BoxFit.cover
            // to fill edge-to-edge and crop instead.
            fit: BoxFit.fitWidth,
            child: SizedBox(
              width: size.height,
              height: size.width,
              child: CameraPreview(controller),
            ),
          ),
          if (aspect.crops)
            IgnorePointer(child: _CropGuide(aspect: aspect, available: Size(constraints.maxWidth, constraints.maxHeight))),
        ],
      ),
    );
  }
}

/// Outlines the region that survives the render-time crop for [aspect].
/// The recording itself is untouched — this only previews the share shape.
class _CropGuide extends StatelessWidget {
  const _CropGuide({required this.aspect, required this.available});

  final AspectPreset aspect;
  final Size available;

  @override
  Widget build(BuildContext context) {
    final ratio = aspect.ratio;
    var box = Size(available.width, available.width / ratio);
    if (box.height > available.height) {
      box = Size(available.height * ratio, available.height);
    }

    return Center(
      child: Container(
        width: box.width,
        height: box.height,
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white.withValues(alpha: 0.55), width: 1.5),
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    );
  }
}

/// Read-only recap of what the setup sheet chose, so the viewfinder stays clear
/// of controls that would need a sensor restart to honour.
class _SetupBadge extends StatelessWidget {
  const _SetupBadge({required this.setup});

  final CaptureSetup setup;

  @override
  Widget build(BuildContext context) {
    final length = setup.targetSeconds;
    final labels = [
      setup.aspect.label,
      switch (setup.quality) {
        ResolutionPreset.ultraHigh => 'UHD',
        ResolutionPreset.veryHigh => 'FHD',
        ResolutionPreset.high => 'HD',
        ResolutionPreset.medium || ResolutionPreset.low => 'SD',
        ResolutionPreset.max => 'MAX',
      },
      setup.preferFrontCamera ? 'FRONT' : 'BACK',
      length == null ? 'MANUAL' : '${length}s',
      for (final option in setup.effectsOrDefault.chosen) option.label,
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        labels.join(' · ').toUpperCase(),
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// Audio is off by default; declared in one place so the permission request
/// and the recorder can never disagree about it.
const bool kRecordWithAudio = false;

class _Busy extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator(color: Color(0xFFB8F36B)));
}

class _Blocked extends StatelessWidget {
  const _Blocked({
    required this.message,
    required this.showRetry,
    required this.showSettings,
    required this.onRetry,
  });

  final String message;
  final bool showRetry;
  final bool showSettings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, size: 56, color: Colors.white38),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                if (showSettings)
                  OutlinedButton(
                    onPressed: openAppSettings,
                    child: const Text('OPEN SETTINGS'),
                  ),
                if (showRetry)
                  FilledButton(
                    onPressed: onRetry,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFB8F36B),
                      foregroundColor: const Color(0xFF101114),
                    ),
                    child: const Text('TRY AGAIN'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, color: Colors.white),
      style: IconButton.styleFrom(backgroundColor: Colors.black45),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _IconAction(
      icon: Icons.close_rounded,
      tooltip: 'Cancel',
      onPressed: enabled ? () => Navigator.of(context).maybePop() : null,
    );
  }
}

class _RecordingBadge extends StatelessWidget {
  const _RecordingBadge({required this.elapsed, required this.limit});

  final Duration elapsed;
  final Duration limit;

  @override
  Widget build(BuildContext context) {
    final seconds = (elapsed.inMilliseconds / 1000).toStringAsFixed(1);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _PulseDot(),
          const SizedBox(width: 8),
          Text(
            '$seconds / ${limit.inSeconds}s',
            style: const TextStyle(
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PulseDot extends StatefulWidget {
  const _PulseDot();

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1).animate(_animation),
      child: Container(
        width: 10,
        height: 10,
        decoration: const BoxDecoration(color: Color(0xFFFF5A5A), shape: BoxShape.circle),
      ),
    );
  }
}

class _Shutter extends StatelessWidget {
  const _Shutter({
    required this.recording,
    required this.busy,
    required this.remaining,
    required this.onPressed,
  });

  final bool recording;
  final bool busy;
  final Duration remaining;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy)
          const Padding(
            padding: EdgeInsets.only(bottom: 14),
            child: Text(
              'SAVING…',
              style: TextStyle(color: Colors.white70, letterSpacing: 1.4, fontSize: 12),
            ),
          )
        else if (recording)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              '${remaining.isNegative ? 0 : (remaining.inMilliseconds / 1000).ceil()}s LEFT',
              style: const TextStyle(color: Colors.white70, letterSpacing: 1.4, fontSize: 12),
            ),
          ),
        GestureDetector(
          onTap: busy ? null : onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: recording ? 66 : 76,
            height: recording ? 66 : 76,
            decoration: BoxDecoration(
              // borderRadius alone drives the circle -> rounded-square morph;
              // BoxShape.circle cannot coexist with it and asserts.
              color: recording ? const Color(0xFFFF5A5A) : Colors.white,
              border: Border.all(
                color: recording ? Colors.white : const Color(0xFFB8F36B),
                width: 4,
              ),
              borderRadius: BorderRadius.circular(recording ? 12 : 38),
            ),
          ),
        ),
      ],
    );
  }
}
