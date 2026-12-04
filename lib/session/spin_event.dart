import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter/foundation.dart';

import '../capture/aspect_preset.dart';
import '../capture/capture_setup.dart';
import '../edit_plan/effects.dart';
import '../edit_plan/motion_sequence.dart';
import '../edit_plan/style.dart';
import '../storage/clip_storage.dart';

/// The look of one booth event: music, frame and share shape decided once, up
/// front, before any clip is recorded.
///
/// A 360-booth party is planned like a photo booth — one song, one border, one
/// crop for the whole night. Recording a guest should not ask for those again,
/// so every clip captured under an event inherits this, and the editor only
/// offers the choices that genuinely differ per person: how much of the take to
/// keep and which spin to apply to it.
class SpinEvent {
  const SpinEvent({
    required this.name,
    required this.createdAt,
    this.id = '',
    this.musicPath = '',
    this.musicTrimStartMs = 0,
    this.musicTrimEndMs = 0,
    this.musicVolume = 1.0,
    this.musicLoop = true,
    this.musicFadeInMs = 0,
    this.musicFadeOutMs = 0,
    this.musicCredit = '',
    this.musicLicense = '',
    this.musicSourceUrl = '',
    this.musicSourceLabel = '',
    this.musicTrimPresets = const [],
    this.activeMusicTrimPresetId = '',
    this.frameId = 'none',
    this.overlay = OverlayStyle.none,
    // Matches AspectPreset.full.id; a const default cannot read that property.
    this.aspectId = '9:16',
    this.quality = ResolutionPreset.veryHigh,
    this.preferFrontCamera = true,
    this.targetSeconds,
    this.motionEffectId = 'boomerang',
    this.motionTemplates = const [],
    this.motionSequence,
    this.sequencePresets = const [],
  });

  final String name;
  final DateTime createdAt;

  /// Stable identity for this planned night; older saved events may have none.
  final String id;

  /// The song imported for the whole event, or empty for none. Stored as an
  /// absolute path inside app-private storage, so moving the original file in
  /// Downloads cannot break the rest of the night.
  final String musicPath;

  /// Window inside [musicPath] that plays under each spin. Zero-length means
  /// "not probed yet", which the renderer treats as the whole song.
  final int musicTrimStartMs;
  final int musicTrimEndMs;
  final double musicVolume;
  final bool musicLoop;
  final int musicFadeInMs;
  final int musicFadeOutMs;
  final String musicCredit;
  final String musicLicense;
  final String musicSourceUrl;
  final String musicSourceLabel;
  final List<MusicTrimPreset> musicTrimPresets;
  final String activeMusicTrimPresetId;

  /// Id within [FrameStyle.presets].
  final String frameId;

  /// Tonight's logo, laid over every spin. [OverlayStyle.none] when unset.
  ///
  /// Stored whole rather than as an id like the border: a song and a picture are
  /// imported files chosen per night, so there is no shipped catalogue to index.
  final OverlayStyle overlay;

  /// Id within [AspectPreset.all].
  final String aspectId;

  /// Sensor settings, carried so recording stays consistent across guests.
  final ResolutionPreset quality;
  final bool preferFrontCamera;

  /// Seconds to record before stopping on its own; null means "until I tap".
  final int? targetSeconds;

  /// Id within the built-in catalogue or a saved motion template.
  final String motionEffectId;

  /// Named motions reusable by every guest in this event.
  final List<MotionTemplate> motionTemplates;

  /// The authored routine every new clip inherits, when one was built.
  final MotionSequence? motionSequence;

  /// Named routines saved for this event and offered in the sequence builder.
  final List<MotionPreset> sequencePresets;

  bool get hasMusic => musicPath.isNotEmpty;

  FrameStyle get frame => FrameStyle.presets.firstWhere(
    (style) => style.id == frameId,
    orElse: () => FrameStyle.none,
  );

  AspectPreset get aspect => AspectPreset.all.firstWhere(
    (preset) => preset.id == aspectId,
    orElse: () => AspectPreset.full,
  );

  /// The track handed to every plan built under this event. Null when no song
  /// was chosen; a zero-length window becomes the whole song rather than an
  /// invalid empty selection.
  AudioTrack? get musicTrack {
    if (!hasMusic) return null;
    final end = musicTrimEndMs > musicTrimStartMs ? musicTrimEndMs : 0;
    return AudioTrack(
      sourcePath: musicPath,
      trimStartMs: musicTrimStartMs,
      // An unprobed song has no known length; the renderer caps the audio at
      // the output duration anyway, so the window simply stays open.
      trimEndMs: end > musicTrimStartMs ? end : musicTrimStartMs + 15000,
      volume: musicVolume,
      loop: musicLoop,
      fadeInMs: musicFadeInMs,
      fadeOutMs: musicFadeOutMs,
      credit: musicCredit,
      license: musicLicense,
      sourceUrl: musicSourceUrl,
      sourceLabel: musicSourceLabel,
    );
  }

  /// Framing decisions the recorder and editor need, derived from the event so
  /// a per-clip sheet never has to ask again. The song and border travel with it
  /// for the same reason: they belong to the night, not to one guest.
  CaptureSetup get captureSetup {
    final saved = motionTemplates
        .where((template) => template.id == motionEffectId)
        .firstOrNull;
    return CaptureSetup(
      quality: quality,
      preferFrontCamera: preferFrontCamera,
      aspect: aspect,
      effects: EffectSelection.of([
        saved?.option ??
            kDefaultEffectCatalog.firstWhere(
              (option) => option.id == motionEffectId,
              orElse: () => kBoomerang,
            ),
      ]),
      targetSeconds: targetSeconds,
      music: musicTrack,
      frame: frame,
      overlay: overlay,
      motionTemplates: motionTemplates,
      sequence: motionSequence,
      sequencePresets: sequencePresets,
    );
  }

  SpinEvent copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    Object? musicPath,
    int? musicTrimStartMs,
    int? musicTrimEndMs,
    double? musicVolume,
    bool? musicLoop,
    int? musicFadeInMs,
    int? musicFadeOutMs,
    String? musicCredit,
    String? musicLicense,
    String? musicSourceUrl,
    String? musicSourceLabel,
    List<MusicTrimPreset>? musicTrimPresets,
    String? activeMusicTrimPresetId,
    String? frameId,
    OverlayStyle? overlay,
    String? aspectId,
    ResolutionPreset? quality,
    bool? preferFrontCamera,
    Object? targetSeconds,
    String? motionEffectId,
    List<MotionTemplate>? motionTemplates,
    Object? motionSequence,
    List<MotionPreset>? sequencePresets,
  }) {
    // "Not supplied" and "supplied as null" both keep the current value; only
    // the sentinel changes it to unset. Each case stays its own branch: folding
    // them into one `||` lets the compiler treat the constant sentinel argument
    // as matching the null test, so clearing a song would silently keep it.
    final String nextMusicPath;
    if (identical(musicPath, clearField)) {
      nextMusicPath = '';
    } else if (musicPath == null) {
      nextMusicPath = this.musicPath;
    } else {
      nextMusicPath = musicPath as String;
    }

    int? nextTargetSeconds;
    if (identical(targetSeconds, clearField)) {
      nextTargetSeconds = null;
    } else if (targetSeconds == null) {
      nextTargetSeconds = this.targetSeconds;
    } else {
      nextTargetSeconds = targetSeconds as int;
    }

    final MotionSequence? nextMotionSequence;
    if (identical(motionSequence, clearField)) {
      nextMotionSequence = null;
    } else if (motionSequence == null) {
      nextMotionSequence = this.motionSequence;
    } else {
      nextMotionSequence = motionSequence as MotionSequence;
    }

    return SpinEvent(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
      musicPath: nextMusicPath,
      musicTrimStartMs: musicTrimStartMs ?? this.musicTrimStartMs,
      musicTrimEndMs: musicTrimEndMs ?? this.musicTrimEndMs,
      musicVolume: musicVolume ?? this.musicVolume,
      musicLoop: musicLoop ?? this.musicLoop,
      musicFadeInMs: musicFadeInMs ?? this.musicFadeInMs,
      musicFadeOutMs: musicFadeOutMs ?? this.musicFadeOutMs,
      musicCredit: musicCredit ?? this.musicCredit,
      musicLicense: musicLicense ?? this.musicLicense,
      musicSourceUrl: musicSourceUrl ?? this.musicSourceUrl,
      musicSourceLabel: musicSourceLabel ?? this.musicSourceLabel,
      musicTrimPresets: musicTrimPresets ?? this.musicTrimPresets,
      activeMusicTrimPresetId:
          activeMusicTrimPresetId ?? this.activeMusicTrimPresetId,
      frameId: frameId ?? this.frameId,
      overlay: overlay ?? this.overlay,
      aspectId: aspectId ?? this.aspectId,
      quality: quality ?? this.quality,
      preferFrontCamera: preferFrontCamera ?? this.preferFrontCamera,
      targetSeconds: nextTargetSeconds,
      motionEffectId: motionEffectId ?? this.motionEffectId,
      motionTemplates: motionTemplates ?? this.motionTemplates,
      motionSequence: nextMotionSequence,
      sequencePresets: sequencePresets ?? this.sequencePresets,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.toIso8601String(),
    'musicPath': musicPath,
    'musicTrimStartMs': musicTrimStartMs,
    'musicTrimEndMs': musicTrimEndMs,
    'musicVolume': musicVolume,
    'musicLoop': musicLoop,
    'musicFadeInMs': musicFadeInMs,
    'musicFadeOutMs': musicFadeOutMs,
    'musicCredit': musicCredit,
    'musicLicense': musicLicense,
    'musicSourceUrl': musicSourceUrl,
    'musicSourceLabel': musicSourceLabel,
    'musicTrimPresets': musicTrimPresets
        .map((preset) => preset.toJson())
        .toList(),
    'activeMusicTrimPresetId': activeMusicTrimPresetId,
    'frameId': frameId,
    'overlay': overlay.isNone ? null : overlay.toJson(),
    'aspectId': aspectId,
    'quality': quality.name,
    'preferFrontCamera': preferFrontCamera,
    'targetSeconds': targetSeconds,
    'motionEffectId': motionEffectId,
    'motionTemplates': motionTemplates
        .map((template) => template.toJson())
        .toList(),
    if (motionSequence != null) 'motionSequence': motionSequence!.toJson(),
    'sequencePresets': sequencePresets
        .map((preset) => preset.toJson())
        .toList(),
  };

  factory SpinEvent.fromJson(Map<String, dynamic> json) => SpinEvent(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? 'EVENT',
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    musicPath: json['musicPath'] as String? ?? '',
    musicTrimStartMs: _int(json['musicTrimStartMs']),
    musicTrimEndMs: _int(json['musicTrimEndMs']),
    musicVolume: (json['musicVolume'] as num?)?.toDouble() ?? 1.0,
    musicLoop: json['musicLoop'] as bool? ?? true,
    musicFadeInMs: _int(json['musicFadeInMs']),
    musicFadeOutMs: _int(json['musicFadeOutMs']),
    musicCredit: json['musicCredit'] as String? ?? '',
    musicLicense: json['musicLicense'] as String? ?? '',
    musicSourceUrl: json['musicSourceUrl'] as String? ?? '',
    musicSourceLabel: json['musicSourceLabel'] as String? ?? '',
    musicTrimPresets: json['musicTrimPresets'] is List
        ? (json['musicTrimPresets'] as List)
              .whereType<Map<String, dynamic>>()
              .map(MusicTrimPreset.fromJson)
              .toList(growable: false)
        : const [],
    activeMusicTrimPresetId: json['activeMusicTrimPresetId'] as String? ?? '',
    frameId: json['frameId'] as String? ?? 'none',
    overlay: OverlayStyle.fromJson(
      json['overlay'] is Map<String, dynamic>
          ? json['overlay'] as Map<String, dynamic>
          : null,
    ),
    aspectId: json['aspectId'] as String? ?? AspectPreset.full.id,
    quality: ResolutionPreset.values.firstWhere(
      (preset) => preset.name == json['quality'],
      orElse: () => ResolutionPreset.veryHigh,
    ),
    preferFrontCamera: json['preferFrontCamera'] as bool? ?? true,
    targetSeconds: json['targetSeconds'] == null
        ? null
        : _int(json['targetSeconds']),
    motionEffectId: json['motionEffectId'] as String? ?? 'boomerang',
    motionTemplates: json['motionTemplates'] is List
        ? (json['motionTemplates'] as List)
              .whereType<Map<String, dynamic>>()
              .map(MotionTemplate.fromJson)
              .toList(growable: false)
        : const [],
    motionSequence: MotionSequence.fromJson(json['motionSequence']),
    sequencePresets: json['sequencePresets'] is List
        ? (json['sequencePresets'] as List)
              .map(MotionPreset.fromJson)
              .whereType<MotionPreset>()
              .toList(growable: false)
        : const [],
  );

  static int _int(Object? value) => value is num ? value.toInt() : 0;

  @override
  bool operator ==(Object other) =>
      other is SpinEvent &&
      other.id == id &&
      other.name == name &&
      other.musicPath == musicPath &&
      other.musicTrimStartMs == musicTrimStartMs &&
      other.musicTrimEndMs == musicTrimEndMs &&
      other.musicVolume == musicVolume &&
      other.musicLoop == musicLoop &&
      other.musicFadeInMs == musicFadeInMs &&
      other.musicFadeOutMs == musicFadeOutMs &&
      other.musicCredit == musicCredit &&
      other.musicLicense == musicLicense &&
      other.musicSourceUrl == musicSourceUrl &&
      other.musicSourceLabel == musicSourceLabel &&
      listEquals(other.musicTrimPresets, musicTrimPresets) &&
      other.activeMusicTrimPresetId == activeMusicTrimPresetId &&
      other.frameId == frameId &&
      other.overlay == overlay &&
      other.aspectId == aspectId &&
      other.quality == quality &&
      other.preferFrontCamera == preferFrontCamera &&
      other.targetSeconds == targetSeconds &&
      other.motionEffectId == motionEffectId &&
      listEquals(other.motionTemplates, motionTemplates) &&
      other.motionSequence == motionSequence &&
      listEquals(other.sequencePresets, sequencePresets);

  @override
  int get hashCode => Object.hashAll([
    id,
    name,
    musicPath,
    musicTrimStartMs,
    musicTrimEndMs,
    musicVolume,
    musicLoop,
    musicFadeInMs,
    musicFadeOutMs,
    musicCredit,
    musicLicense,
    musicSourceUrl,
    musicSourceLabel,
    Object.hashAll(musicTrimPresets),
    activeMusicTrimPresetId,
    frameId,
    overlay,
    aspectId,
    quality,
    preferFrontCamera,
    targetSeconds,
    motionEffectId,
    Object.hashAll(motionTemplates),
    motionSequence,
    Object.hashAll(sequencePresets),
  ]);
}

/// Marker meaning "set this optional field back to unset" in
/// [SpinEvent.copyWith]; a plain `null` there means "leave it alone".
const Object clearField = _Clear();

class _Clear {
  const _Clear();
}

class ArchivedEvent {
  const ArchivedEvent({required this.event, required this.closedAt});

  final SpinEvent event;
  final DateTime closedAt;

  Map<String, dynamic> toJson() => {
    'event': event.toJson(),
    'closedAt': closedAt.toIso8601String(),
  };

  factory ArchivedEvent.fromJson(Map<String, dynamic> json) => ArchivedEvent(
    event: SpinEvent.fromJson(
      json['event'] is Map<String, dynamic>
          ? json['event'] as Map<String, dynamic>
          : const {},
    ),
    closedAt:
        DateTime.tryParse(json['closedAt'] as String? ?? '') ?? DateTime.now(),
  );

  @override
  bool operator ==(Object other) =>
      other is ArchivedEvent &&
      other.event == event &&
      other.closedAt == closedAt;

  @override
  int get hashCode => Object.hash(event, closedAt);
}

/// Holds the event currently being run, and the last-used one to seed a new
/// event with.
///
/// Persisted for the same reason the sessions are: a booth restart in the middle
/// of a party must not lose the song, because re-picking it stalls the queue.
class EventStore extends ChangeNotifier {
  static const _fileName = 'spincut_event.json';

  SpinEvent? _current;
  SpinEvent? _lastUsed;
  final List<ArchivedEvent> _archive = [];
  bool _loaded = false;
  bool _writing = false;

  SpinEvent? get current => _current;

  List<ArchivedEvent> get archive => List.unmodifiable(_archive);

  static int _eventSequence = 0;

  static String newEventId() =>
      'event_${DateTime.now().microsecondsSinceEpoch}_${_eventSequence++}';

  /// What a NEW EVENT sheet starts from: the running event if there is one,
  /// otherwise the last one configured.
  SpinEvent get draft => _current ?? _lastUsed ?? _seed();

  bool get hasEvent => _current != null;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final path = await ClipStorage.rootPath();
    if (path == null) return;
    try {
      final file = File(_join(path, _fileName));
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      _current = _readEvent(decoded['current']);
      _lastUsed = _readEvent(decoded['lastUsed']);
      _archive
        ..clear()
        ..addAll(
          decoded['archive'] is List
              ? (decoded['archive'] as List)
                    .whereType<Map<String, dynamic>>()
                    .map(ArchivedEvent.fromJson)
              : const <ArchivedEvent>[],
        );
      notifyListeners();
    } on Object catch (error) {
      // A corrupt file must not stop the booth from opening.
      debugPrint('SpinCut: event load failed: $error');
    }
  }

  static SpinEvent? _readEvent(Object? value) =>
      value is Map<String, dynamic> ? SpinEvent.fromJson(value) : null;

  void start(SpinEvent event) {
    final running = _current;
    if (running != null && running.id != event.id) _archiveEvent(running);
    _current = event;
    _lastUsed = event;
    notifyListeners();
    unawaited(_save());
  }

  void _archiveEvent(SpinEvent event) {
    _archive.insert(0, ArchivedEvent(event: event, closedAt: DateTime.now()));
    if (_archive.length > 100) _archive.removeLast();
  }

  /// Changes the running event, keeping the party's look live for the next clip.
  void update(SpinEvent Function(SpinEvent) change) {
    final event = _current;
    if (event == null) return;
    _current = change(event);
    _lastUsed = _current;
    notifyListeners();
    unawaited(_save());
  }

  void close() {
    final event = _current;
    if (event != null) _archiveEvent(event);
    _current = null;
    notifyListeners();
    unawaited(_save());
  }

  void clearArchive() {
    if (_archive.isEmpty) return;
    _archive.clear();
    notifyListeners();
    unawaited(_save());
  }

  static SpinEvent _seed() =>
      SpinEvent(name: 'EVENT', createdAt: DateTime.now());

  static String _join(String dir, String name) =>
      '$dir${Platform.pathSeparator}$name';

  /// Serialised so two saves cannot interleave and truncate the file.
  Future<void> _save() async {
    while (_writing) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    _writing = true;
    try {
      final root = await ClipStorage.rootPath();
      if (root == null) return;
      final file = File(_join(root, _fileName));
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'current': _current?.toJson(),
          'lastUsed': _lastUsed?.toJson(),
          'archive': _archive.map((entry) => entry.toJson()).toList(),
        }),
      );
    } on Object catch (error) {
      debugPrint('SpinCut: event save failed: $error');
    } finally {
      _writing = false;
    }
  }
}
