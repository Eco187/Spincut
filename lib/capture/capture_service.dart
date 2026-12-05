import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:permission_handler/permission_handler.dart';

/// The result of one successful recording, ready to become an EditPlan.
class CapturedClip {
  const CapturedClip({
    required this.file,
    required this.duration,
    required this.lensDirection,
  });

  final File file;
  final Duration duration;
  final CameraLensDirection lensDirection;
}

enum CapturePermissionIssue {
  cameraDenied,
  cameraPermanentlyDenied,
  audioDenied,
  audioPermanentlyDenied,
}

extension CapturePermissionIssueCopy on CapturePermissionIssue {
  String get message => switch (this) {
    CapturePermissionIssue.cameraDenied =>
      'SpinCut needs the camera to record your spin.',
    CapturePermissionIssue.cameraPermanentlyDenied =>
      'Camera access is turned off for SpinCut. Enable it in Settings.',
    CapturePermissionIssue.audioDenied =>
      'Microphone access was declined, so recording is unavailable.',
    CapturePermissionIssue.audioPermanentlyDenied =>
      'Microphone access is turned off for SpinCut. Enable it in Settings.',
  };

  bool get opensSettings =>
      this == CapturePermissionIssue.cameraPermanentlyDenied ||
      this == CapturePermissionIssue.audioPermanentlyDenied;
}

/// Owns nothing but camera setup and permissions, so the widget layer never
/// has to reason about either plugin.
class CaptureService {
  const CaptureService();

  /// Boomerangs get silent output, so recording audio only costs a permission
  /// prompt and codec time. Flip this if source audio starts mattering.
  static const bool _includeAudio = false;

  /// Offered in the viewfinder, best first. The camera plugin exposes presets
  /// only — it silently substitutes a lower resolution when a device cannot
  /// produce one — so "what actually came out" is read back off the sensor
  /// after initialising rather than assumed from the label.
  static const List<ResolutionPreset> _availablePresets = [
    ResolutionPreset.ultraHigh,
    ResolutionPreset.veryHigh,
    ResolutionPreset.high,
    ResolutionPreset.medium,
    ResolutionPreset.low,
  ];

  static List<ResolutionPreset> get qualityPresets => _availablePresets;

  /// Presets are hints, not guarantees, so walk from the requested quality down
  /// until a controller actually initialises on this sensor.
  ///
  /// [fps] is a request, not a promise: CameraX only exposes a high frame rate
  /// at some resolutions, so a failed open is retried at the same resolution
  /// without the cap before dropping quality. A phone that cannot do 60 simply
  /// records at its own rate, which the probe reads back later.
  Future<CameraController> openCamera(
    CameraDescription description, {
    ResolutionPreset preset = ResolutionPreset.veryHigh,
    int? fps = 60,
  }) async {
    Object? lastError;

    for (final candidate in _qualityOrder(preset)) {
      for (final rate in fps == null ? const <int?>[null] : <int?>[fps, null]) {
        final controller = CameraController(
          description,
          candidate,
          enableAudio: _includeAudio,
          fps: rate,
        );
        try {
          await controller.initialize();
          return controller;
        } on Object catch (error) {
          lastError = error;
          await disposeQuietly(controller);
        }
      }
    }

    throw CaptureOpenException(lastError ?? 'No camera available');
  }

  /// The requested preset followed by everything below it, worst last.
  @visibleForTesting
  static List<ResolutionPreset> qualityFallbackOrder(ResolutionPreset start) =>
      _qualityOrder(start);

  static List<ResolutionPreset> _qualityOrder(ResolutionPreset start) {
    final index = _availablePresets.indexOf(start);
    // Unknown value: fall back to the whole ladder from the top.
    return _availablePresets.sublist(index < 0 ? 0 : index);
  }

  /// Requests anything the OS hasn't already answered for.
  ///
  /// Returns null when cleared to record, otherwise the reason to display.
  Future<CapturePermissionIssue?> ensurePermissions({
    required bool withAudio,
  }) async {
    final cameraStatus = await Permission.camera.request();
    if (!cameraStatus.isGranted) {
      return cameraStatus.isPermanentlyDenied
          ? CapturePermissionIssue.cameraPermanentlyDenied
          : CapturePermissionIssue.cameraDenied;
    }

    if (!withAudio) return null;

    final audioStatus = await Permission.microphone.request();
    if (!audioStatus.isGranted) {
      return audioStatus.isPermanentlyDenied
          ? CapturePermissionIssue.audioPermanentlyDenied
          : CapturePermissionIssue.audioDenied;
    }
    return null;
  }

  Future<void> disposeQuietly(CameraController controller) async {
    try {
      await controller.dispose();
    } on Object catch (_) {
      // Disposing an uninitialised controller throws; nothing to recover.
    }
  }
}

class CaptureOpenException implements Exception {
  const CaptureOpenException(this.reason);

  final Object reason;

  @override
  String toString() => 'Could not open the camera: $reason';
}

/// Drives one recording against an already-initialised controller.
///
/// The caller owns the controller's lifetime; this stops recording once and
/// copies the temporary file somewhere the renderer can rely on.
class RecordingSession {
  RecordingSession(this._controller);

  final CameraController _controller;
  Stopwatch? _stopwatch;

  bool get isRecording => _controller.value.isRecordingVideo;

  Duration get elapsed => _stopwatch?.elapsed ?? Duration.zero;

  Future<void> start() async {
    await _controller.startVideoRecording();
    _stopwatch = Stopwatch()..start();
  }

  Future<CapturedClip> finish(String outputPath) async {
    final XFile file = await _controller.stopVideoRecording();
    _stopwatch?.stop();
    await file.saveTo(outputPath);
    return CapturedClip(
      file: File(outputPath),
      duration: _stopwatch?.elapsed ?? Duration.zero,
      lensDirection: _controller.description.lensDirection,
    );
  }
}
