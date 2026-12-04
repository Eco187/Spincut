import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../capture/aspect_preset.dart';
import '../capture/capture_service.dart';
import '../edit_plan/clip_metadata.dart' show probeAudioDuration;
import '../edit_plan/effects.dart';
import '../edit_plan/motion_sequence.dart';
import '../edit_plan/style.dart';
import '../music/online_music_sheet.dart';
import '../storage/clip_storage.dart';
import '../storage/display_path.dart';
import '../ui/widgets/effect_picker.dart';
import '../ui/widgets/motion_sequence_sheet.dart';
import '../ui/widgets/style_panel.dart';
import 'spin_event.dart';
import '../ui/theme/spin_theme.dart';

/// A song or picture the event sheet can import: a display name plus its bytes.
/// The seam that keeps [_EventSheet] testable — the real picker's `PlatformFile`
/// is wrapped by [PlatformFileAudio], tests hand back a fake.
abstract interface class AudiableFile {
  String get name;
  Future<List<int>> readAsBytes();
}

class PlatformFileAudio implements AudiableFile {
  const PlatformFileAudio(this.file);

  final PlatformFile file;

  @override
  String get name => file.name;

  @override
  Future<List<int>> readAsBytes() => file.readAsBytes();
}

/// Width over height of an image, from its header alone.
///
/// Decoding through [ui.Codec] would need the platform texturing pipeline,
/// which a widget test never starts. Parsing the signature works everywhere and
/// fails quietly to null, which the sheet treats as "not measured yet".
({int width, int height})? readImageAspect(List<int> bytes) {
  final data = Uint8List.fromList(bytes);
  if (data.length < 12) return null;
  final view = ByteData.sublistView(data);
  if (_matches(data, 0, [0x89, 0x50, 0x4E, 0x47])) {
    // IHDR is always the first chunk and always starts 16 bytes in.
    return (width: view.getUint32(16), height: view.getUint32(20));
  }
  if (_matches(data, 0, [0x47, 0x49, 0x46])) {
    return (width: data[6] | (data[7] << 8), height: data[8] | (data[9] << 8));
  }
  if (_matches(data, 0, [0xFF, 0xD8])) {
    var p = 2;
    while (p + 9 < data.length) {
      if (data[p] != 0xFF) {
        p++;
        continue;
      }
      final marker = data[p + 1];
      final length = view.getUint16(p + 2);
      // SOF1..SOFF are the frames that carry dimensions; DHT (0xC4) and the
      // two arithmetic-coding markers sit inside that range but are not frames.
      if (marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC) {
        return (height: view.getUint16(p + 5), width: view.getUint16(p + 7));
      }
      if (length == 0) return null;
      p += 2 + length;
    }
  }
  return null;
}

bool _matches(List<int> data, int at, List<int> signature) {
  if (at + signature.length > data.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (data[at + i] != signature[i]) return false;
  }
  return true;
}

/// Plans the event: one song, one logo, one border, one shape for every guest
/// tonight.
///
/// Returns the configured event, or null if backed out. This is the photo-booth
/// "plan" step — everything here used to be asked per clip, which meant re-picking
/// the same song between every performer.
///
/// [musicDir]/[overlayDir] resolve the folders where imported media is copied.
/// They are asynchronous because path_provider talks to the platform channel.
Future<SpinEvent?> openEventSetup(
  BuildContext context,
  SpinEvent initial, {
  Future<AudiableFile?> Function() pickAudio = _platformPickAudio,
  Future<AudiableFile?> Function() pickImage = _platformPickImage,
  Future<int> Function(String path) musicProbe = probeAudioDuration,
  ({int width, int height})? Function(List<int> bytes) imageProbe =
      readImageAspect,
  Future<String> Function() musicDir = ClipStorage.musicPath,
  Future<String> Function() overlayDir = ClipStorage.overlaysPath,
}) => showModalBottomSheet<SpinEvent>(
  context: context,
  isScrollControlled: true,
  // The sheet can grow to the full screen height; without this its header
  // would slide under the status bar.
  useSafeArea: true,
  backgroundColor: SpinColors.ink,
  builder: (_) => _EventSheet(
    initial: initial,
    pickAudio: pickAudio,
    pickImage: pickImage,
    musicProbe: musicProbe,
    imageProbe: imageProbe,
    musicDir: musicDir,
    overlayDir: overlayDir,
  ),
);

Future<AudiableFile?> _platformPickAudio() =>
    FilePicker.pickFile(type: FileType.audio)
        .then((file) => file == null ? null : PlatformFileAudio(file));

Future<AudiableFile?> _platformPickImage() =>
    FilePicker.pickFile(type: FileType.image)
        .then((file) => file == null ? null : PlatformFileAudio(file));

class _EventSheet extends StatefulWidget {
  const _EventSheet({
    required this.initial,
    required this.pickAudio,
    required this.pickImage,
    required this.musicProbe,
    required this.imageProbe,
    required this.musicDir,
    required this.overlayDir,
  });

  final SpinEvent initial;
  final Future<AudiableFile?> Function() pickAudio;
  final Future<AudiableFile?> Function() pickImage;
  final Future<int> Function(String path) musicProbe;
  final ({int width, int height})? Function(List<int> bytes) imageProbe;
  final Future<String> Function() musicDir;
  final Future<String> Function() overlayDir;

  @override
  State<_EventSheet> createState() => _EventSheetState();
}

class _EventSheetState extends State<_EventSheet> {
  late SpinEvent _draft = widget.initial;

  /// Held for the sheet's lifetime: rebuilding a [TextEditingController] from
  /// [_draft] on every frame would reset the caret after each keystroke.
  late final TextEditingController _name = TextEditingController(
    text: _draft.name,
  );

  /// Length of the event's song, read after import. Zero until the probe lands,
  /// which hides the sliders rather than leaving them dead.
  int _musicDurationMs = 0;

  bool _musicLoading = false;
  bool _overlayLoading = false;

  /// The look preset tapped last, so the hero can show which one is in force.
  String? _activePreset;
  bool _auditioning = false;
  int _auditionPositionMs = 0;
  AudioPlayer? _auditionPlayer;
  StreamSubscription<Duration>? _auditionPosition;
  StreamSubscription<void>? _auditionComplete;
  int _auditionGeneration = 0;

  /// False until the logo's header has been read. Its height follows from the
  /// aspect, so the preview cannot place the picture honestly before then.
  bool _overlayAspectKnown = false;

  /// Names claimed by an import in this sheet, so a re-pick never overwrites a
  /// song still pointed at by the draft.
  final Set<String> _importedNames = {};

  @override
  void initState() {
    super.initState();
    // The draft may carry a song chosen earlier in the night; its length is not
    // in the event record, so re-read it or the sliders stay hidden forever.
    if (_draft.hasMusic) unawaited(_probe(_draft.musicPath));
    // A logo's shape is likewise not stored — it is measured when imported —
    // so reopening the sheet has to read the file again before the preview can
    // place the picture at its real height.
    if (!_draft.overlay.isNone) {
      unawaited(_measureOverlay(File(_draft.overlay.sourcePath)));
    }
  }

  @override
  void dispose() {
    unawaited(_auditionPosition?.cancel());
    unawaited(_auditionComplete?.cancel());
    unawaited(_auditionPlayer?.dispose());
    _name.dispose();
    super.dispose();
  }

  Future<void> _probe(String path) async {
    try {
      final durationMs = await widget.musicProbe(path);
      if (!mounted) return;
      setState(() => _musicDurationMs = durationMs);
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not read that song: $error')),
      );
    }
  }

  /// Reads the logo's dimensions and folds them into the draft, so the encoder
  /// and this sheet's preview are given the same shape rather than each
  /// guessing one.
  Future<void> _measureOverlay(File file) async {
    ({int width, int height})? size;
    try {
      size = widget.imageProbe(await file.readAsBytes());
    } on Object {
      size = null;
    }
    final measured = size;
    if (!mounted ||
        measured == null ||
        measured.width <= 0 ||
        measured.height <= 0) {
      return;
    }
    setState(() {
      _overlayAspectKnown = true;
      _draft = _draft.copyWith(
        overlay: _draft.overlay.copyWith(
          aspect: measured.width / measured.height,
        ),
      );
    });
  }

  Future<void> _pickMusic() async {
    if (_musicLoading) return;
    final AudiableFile? picked;
    try {
      picked = await widget.pickAudio();
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open the file picker: $error')),
      );
      return;
    }
    if (picked == null || !mounted) return;

    setState(() => _musicLoading = true);
    final String importedPath;
    try {
      importedPath = await _import(picked, widget.musicDir);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _musicLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not add that song: $error')),
      );
      return;
    }
    if (!mounted) return;
    await _stopAudition();
    if (!mounted) return;
    setState(() {
      _draft = _draft.copyWith(
        musicPath: importedPath,
        musicCredit: '',
        musicLicense: '',
        musicSourceUrl: '',
        musicSourceLabel: '',
        musicTrimPresets: const [],
        activeMusicTrimPresetId: '',
      );
    });
    await _probe(importedPath);
    if (!mounted) return;
    setState(() {
      _musicLoading = false;
      // A new song replaces the old window; default to the opening 15 s, which
      // covers a spin even before the probe has told us anything.
      _draft = _draft.copyWith(
        musicTrimStartMs: 0,
        musicTrimEndMs: _musicDurationMs > 0
            ? _musicDurationMs.clamp(200, _musicDurationMs)
            : 15000,
      );
    });
  }

  Future<void> _searchMusic() async {
    if (_musicLoading) return;
    final track = await openOnlineMusicSheet(context);
    if (track == null || !mounted) return;
    setState(() => _musicLoading = true);
    await _stopAudition();
    if (!mounted) return;
    setState(() {
      _draft = _draft.copyWith(
        musicPath: track.localPath,
        musicCredit: track.credit,
        musicLicense: track.license,
        musicSourceUrl: track.sourceUrl,
        musicSourceLabel: track.title,
        musicTrimPresets: const [],
        activeMusicTrimPresetId: '',
      );
    });
    await _probe(track.localPath);
    if (!mounted) return;
    setState(() {
      _musicLoading = false;
      _draft = _draft.copyWith(
        musicTrimStartMs: 0,
        musicTrimEndMs: _musicDurationMs > 0
            ? _musicDurationMs.clamp(200, _musicDurationMs)
            : 15000,
      );
    });
  }

  Future<void> _toggleAudition() async {
    if (!_draft.hasMusic) return;
    if (_auditioning) {
      await _stopAudition();
      return;
    }
    final generation = ++_auditionGeneration;
    final player = _auditionPlayer ??= AudioPlayer();
    _auditionPosition ??= player.onPositionChanged.listen((position) {
      if (!mounted || generation != _auditionGeneration) return;
      final ms = position.inMilliseconds;
      if (!_draft.musicLoop && ms >= _draft.musicTrimEndMs) {
        unawaited(_stopAudition());
      } else if (_draft.musicLoop && ms >= _draft.musicTrimEndMs) {
        unawaited(player.seek(Duration(milliseconds: _draft.musicTrimStartMs)));
      } else {
        setState(() => _auditionPositionMs = ms);
      }
    });
    _auditionComplete ??= player.onPlayerComplete.listen((_) {
      if (mounted && generation == _auditionGeneration && _auditioning) {
        unawaited(_stopAudition());
      }
    });
    try {
      await player.stop();
      await player.setSourceDeviceFile(_draft.musicPath);
      await player.setVolume(_draft.musicVolume);
      await player.setReleaseMode(
        _draft.musicLoop ? ReleaseMode.loop : ReleaseMode.stop,
      );
      await player.seek(Duration(milliseconds: _draft.musicTrimStartMs));
      if (!mounted || generation != _auditionGeneration) return;
      setState(() {
        _auditioning = true;
        _auditionPositionMs = _draft.musicTrimStartMs;
      });
      await player.resume();
    } on Object catch (error) {
      if (!mounted || generation != _auditionGeneration) return;
      setState(() => _auditioning = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not play that song: $error')),
      );
    }
  }

  Future<void> _stopAudition() async {
    _auditionGeneration++;
    await _auditionPlayer?.pause();
    if (mounted && _auditioning) setState(() => _auditioning = false);
  }

  Future<void> _saveTrim({bool asNew = false}) async {
    if (!_draft.hasMusic) return;
    final active = asNew
        ? null
        : _draft.musicTrimPresets
              .where((preset) => preset.id == _draft.activeMusicTrimPresetId)
              .firstOrNull;
    final label = await showDialog<String>(
      context: context,
      builder: (context) => _TrimNameDialog(
        title: active == null ? 'Save this trim' : 'Update this trim',
        initialLabel:
            active?.label ?? 'Trim ${_draft.musicTrimPresets.length + 1}',
      ),
    );
    if (label == null || label.isEmpty || !mounted) return;
    setState(() {
      final id = active?.id ?? '${DateTime.now().millisecondsSinceEpoch}';
      final next = MusicTrimPreset(
        id: id,
        label: label,
        startMs: _draft.musicTrimStartMs,
        endMs: _draft.musicTrimEndMs,
        volume: _draft.musicVolume,
        loop: _draft.musicLoop,
        fadeInMs: _draft.musicFadeInMs,
        fadeOutMs: _draft.musicFadeOutMs,
      );
      final presets = [
        for (final preset in _draft.musicTrimPresets)
          if (preset.id == id) next else preset,
        if (!_draft.musicTrimPresets.any((preset) => preset.id == id)) next,
      ];
      _draft = _draft.copyWith(
        musicTrimPresets: presets,
        activeMusicTrimPresetId: id,
      );
    });
  }

  Future<void> _saveMotion() async {
    final active = _draft.motionTemplates
        .where((template) => template.id == _draft.motionEffectId)
        .firstOrNull;
    final current = _draft.captureSetup.effects[EffectCategory.motion];
    if (current == null) return;
    final label = await showDialog<String>(
      context: context,
      builder: (context) => _TrimNameDialog(
        title: active == null ? 'Save this motion' : 'Update this motion',
        initialLabel: active?.name ?? current.label,
        fieldLabel: 'Motion name',
      ),
    );
    if (label == null || label.isEmpty || !mounted) return;
    setState(() {
      final id =
          active?.id ?? 'motion_${DateTime.now().millisecondsSinceEpoch}';
      final next = MotionTemplate(
        id: id,
        name: label,
        option: EffectOption(
          id: id,
          label: label,
          category: EffectCategory.motion,
          passes: current.passes,
        ),
      );
      final templates = [
        for (final template in _draft.motionTemplates)
          if (template.id == id) next else template,
        if (!_draft.motionTemplates.any((template) => template.id == id)) next,
      ];
      _draft = _draft.copyWith(motionTemplates: templates, motionEffectId: id);
    });
  }

  void _deleteMotion(String id) => setState(
    () => _draft = _draft.copyWith(
      motionTemplates: [
        for (final template in _draft.motionTemplates)
          if (template.id != id) template,
      ],
      motionEffectId: _draft.motionEffectId == id
          ? kBoomerang.id
          : _draft.motionEffectId,
    ),
  );

  /// Opens the routine builder for the event-wide default spin.
  ///
  /// The event screen cannot know a clip's frame rate or footage length, so it
  /// deliberately skips the footage warning: the routine is a template here,
  /// and the per-guest editor measures it against the actual take.
  Future<void> _editSequence() async {
    final result = await showMotionSequenceSheet(
      context,
      initial: _draft.motionSequence,
      presets: _draft.sequencePresets,
      onSavePreset: _saveSequencePreset,
    );
    if (!mounted || result == null) return;
    setState(() => _draft = _draft.copyWith(motionSequence: result));
  }

  void _saveSequencePreset(String name, MotionSequence sequence) {
    setState(() {
      final id = 'seq_${DateTime.now().millisecondsSinceEpoch}';
      _draft = _draft.copyWith(
        sequencePresets: [
          ..._draft.sequencePresets,
          MotionPreset(id: id, name: name, sequence: sequence),
        ],
      );
    });
  }

  void _clearSequence() =>
      setState(() => _draft = _draft.copyWith(motionSequence: clearField));

  void _deleteSequencePreset(String id) => setState(
    () => _draft = _draft.copyWith(
      sequencePresets: [
        for (final preset in _draft.sequencePresets)
          if (preset.id != id) preset,
      ],
    ),
  );

  void _applyTrim(String id) {
    final preset = _draft.musicTrimPresets
        .where((item) => item.id == id)
        .firstOrNull;
    if (preset == null) return;
    setState(
      () => _draft = _draft.copyWith(
        musicTrimStartMs: preset.startMs,
        musicTrimEndMs: preset.endMs,
        musicVolume: preset.volume,
        musicLoop: preset.loop,
        musicFadeInMs: preset.fadeInMs,
        musicFadeOutMs: preset.fadeOutMs,
        activeMusicTrimPresetId: id,
      ),
    );
  }

  void _deleteTrim(String id) => setState(
    () => _draft = _draft.copyWith(
      musicTrimPresets: [
        for (final preset in _draft.musicTrimPresets)
          if (preset.id != id) preset,
      ],
      activeMusicTrimPresetId: _draft.activeMusicTrimPresetId == id
          ? ''
          : _draft.activeMusicTrimPresetId,
    ),
  );

  /// Copies the picked file into SpinCut's own directory so moving the original
  /// in Downloads cannot break the rest of the night. A song and a logo share
  /// this: both are imported, both must outlive the picker.
  ///
  /// Directory creation and the write are synchronous: every async dart:io call
  /// here would stall inside a widget test's fake-async zone.
  Future<String> _import(
    AudiableFile picked,
    Future<String> Function() dirOf,
  ) async {
    final path = await dirOf();
    final dir = Directory(path);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final target = File(_uniquePath(dir.path, _sanitize(picked.name)));
    target.writeAsBytesSync(await picked.readAsBytes());
    return target.path;
  }

  static String _sanitize(String name) {
    final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
    return cleaned.isEmpty ? 'audio.mp3' : cleaned;
  }

  /// `song.mp3`, `song (2).mp3`, … — never overwrite a song still referenced by
  /// an event saved earlier tonight.
  String _uniquePath(String dir, String name) {
    final separator = dir.contains(Platform.pathSeparator)
        ? Platform.pathSeparator
        : '/';
    final dot = name.lastIndexOf('.');
    final stem = dot <= 0 ? name : name.substring(0, dot);
    final ext = dot <= 0 ? '' : name.substring(dot);
    var candidate = name;
    for (var i = 2; _importedNames.contains(candidate); i++) {
      candidate = '$stem ($i)$ext';
    }
    _importedNames.add(candidate);
    return '$dir$separator$candidate';
  }

  Future<void> _pickOverlay() async {
    if (_overlayLoading) return;
    final AudiableFile? picked;
    try {
      picked = await widget.pickImage();
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open the file picker: $error')),
      );
      return;
    }
    if (picked == null || !mounted) return;

    setState(() {
      _overlayLoading = true;
      // Replaced wholesale rather than edited: a new picture has no known
      // height and should not inherit where the last one sat.
      _draft = _draft.copyWith(overlay: OverlayStyle.none);
      _overlayAspectKnown = false;
    });
    final String importedPath;
    try {
      importedPath = await _import(picked, widget.overlayDir);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _overlayLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not add that image: $error')),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _overlayLoading = false;
      _draft = _draft.copyWith(overlay: OverlayStyle(sourcePath: importedPath));
    });
    await _measureOverlay(File(importedPath));
  }

  void _setMusicTrim(int startMs, int endMs) {
    const minMs = 200;
    final maxEnd = _musicDurationMs > 0 ? _musicDurationMs : endMs;
    final start = startMs.clamp(0, maxEnd - minMs);
    final end = endMs.clamp(start + minMs, maxEnd);
    setState(
      () => _draft = _draft.copyWith(
        musicTrimStartMs: start,
        musicTrimEndMs: end,
      ),
    );
  }

  void _setMusicFades(int fadeInMs, int fadeOutMs) {
    final selectionMs = _draft.musicTrimEndMs - _draft.musicTrimStartMs;
    final maxFade = (selectionMs / 2).clamp(0, 5000).toInt();
    setState(
      () => _draft = _draft.copyWith(
        musicFadeInMs: fadeInMs.clamp(0, maxFade).toInt(),
        musicFadeOutMs: fadeOutMs.clamp(0, maxFade).toInt(),
      ),
    );
  }

  void _setOverlay(OverlayStyle next) =>
      setState(() => _draft = _draft.copyWith(overlay: next));

  /// Applies a whole look in one tap. The name is only filled when the host has
  /// not typed one yet, so a preset never overwrites their words.
  void _applyPreset(_EventPreset preset) {
    setState(() {
      _activePreset = preset.label;
      if (_name.text.trim().isEmpty) _name.text = preset.defaultName;
      _draft = _draft.copyWith(
        name: _name.text.trim(),
        frameId: preset.frameId,
        aspectId: preset.aspectId,
        targetSeconds: preset.seconds,
      );
    });
  }

  void _startEvent() {
    final named = _draft.copyWith(name: _name.text.trim());
    // An unprobed song leaves a zero-length window, which the track getter reads
    // as "whole song from the top". Committing a concrete default here keeps the
    // saved event self-describing.
    final event = named.hasMusic && named.musicTrimEndMs == 0
        ? named.copyWith(musicTrimEndMs: 15000)
        : named;
    Navigator.of(context).pop(event);
  }

  @override
  Widget build(BuildContext context) {
    final event = _draft;
    final summary = [
      '${event.aspect.label} shape',
      event.targetSeconds == null
          ? 'manual stop'
          : '${event.targetSeconds}s clip',
      event.frame.isNone ? 'no frame' : '${event.frame.label} frame',
      event.hasMusic ? 'music on' : 'add music',
    ].join(' · ');

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          10,
          20,
          14 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'EVENT SETUP',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.6,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Set the vibe once. Every guest inherits it.',
                        style: TextStyle(
                          fontSize: 12,
                          color: SpinColors.textDim,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close setup',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SetupHero(
                      activePreset: _activePreset,
                      onPreset: _applyPreset,
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      textCapitalization: TextCapitalization.words,
                      controller: _name,
                      onChanged: (value) =>
                          setState(() => _draft = _draft.copyWith(name: value)),
                      decoration: const InputDecoration(
                        labelText: 'Event name',
                        hintText: 'Rahul\'s birthday',
                        prefixIcon: Icon(Icons.celebration_rounded),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _Group(
                      title: 'MUSIC',
                      subtitle: 'Plays under every spin tonight.',
                      icon: Icons.music_note_rounded,
                      accent: SpinColors.mint,
                      contentPadding: EdgeInsets.zero,
                      children: [
                        MusicPanel(
                          state: MusicPanelState(
                            fileName: _draft.hasMusic
                                ? displayName(_draft.musicPath)
                                : null,
                            durationMs: _musicDurationMs,
                            startMs: _draft.musicTrimStartMs,
                            endMs: _draft.musicTrimEndMs,
                            volume: _draft.musicVolume,
                            loop: _draft.musicLoop,
                            busy: _musicLoading,
                            onPick: _pickMusic,
                            onTrim: _setMusicTrim,
                            onVolume: (volume) => setState(
                              () =>
                                  _draft = _draft.copyWith(musicVolume: volume),
                            ),
                            onLoop: (loop) => setState(
                              () => _draft = _draft.copyWith(musicLoop: loop),
                            ),
                            onClear: () {
                              unawaited(_stopAudition());
                              setState(
                                () => _draft = _draft.copyWith(
                                  musicPath: clearField,
                                  musicTrimStartMs: 0,
                                  musicTrimEndMs: 0,
                                  musicCredit: '',
                                  musicLicense: '',
                                  musicSourceUrl: '',
                                  musicSourceLabel: '',
                                  musicTrimPresets: const [],
                                  activeMusicTrimPresetId: '',
                                ),
                              );
                            },
                            onSearch: _searchMusic,
                            onAudition: () => unawaited(_toggleAudition()),
                            onFade: _setMusicFades,
                            onSaveTrim: () => unawaited(_saveTrim()),
                            onNewTrim: () => unawaited(_saveTrim(asNew: true)),
                            onApplyTrim: _applyTrim,
                            onDeleteTrim: _deleteTrim,
                            auditioning: _auditioning,
                            auditionPositionMs: _auditionPositionMs,
                            fadeInMs: _draft.musicFadeInMs,
                            fadeOutMs: _draft.musicFadeOutMs,
                            trimPresets: _draft.musicTrimPresets,
                            activeTrimPresetId: _draft.activeMusicTrimPresetId,
                          ),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'FRAME',
                      subtitle: 'The border drawn around every spin.',
                      icon: Icons.crop_square_rounded,
                      accent: SpinColors.spark,
                      children: [
                        FramePicker(
                          selected: _draft.frameId,
                          onChanged: (id) => setState(
                            () => _draft = _draft.copyWith(frameId: id),
                          ),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'BANNER / WATERMARK',
                      subtitle:
                          'Add a logo and drag it into place. Every video '
                          'inherits the spot.',
                      icon: Icons.branding_watermark_rounded,
                      accent: SpinColors.coral,
                      contentPadding: EdgeInsets.zero,
                      children: [
                        OverlayPanel(
                          state: OverlayPanelState(
                            fileName: _draft.overlay.isNone
                                ? null
                                : displayName(_draft.overlay.sourcePath),
                            style: _draft.overlay,
                            busy: _overlayLoading,
                            aspectKnown: _overlayAspectKnown,
                            onPick: _pickOverlay,
                            onAnchor: (anchor) => _setOverlay(
                              _draft.overlay.copyWith(anchor: anchor),
                            ),
                            onOffset: (x, y) => _setOverlay(
                              _draft.overlay.copyWith(xOffset: x, yOffset: y),
                            ),
                            onScale: (scale) => _setOverlay(
                              _draft.overlay.copyWith(widthScale: scale),
                            ),
                            onOpacity: (opacity) => _setOverlay(
                              _draft.overlay.copyWith(opacity: opacity),
                            ),
                            onClear: () => setState(
                              () => _draft = _draft.copyWith(
                                overlay: OverlayStyle.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        _PlacementPreview(
                          overlay: _draft.overlay,
                          frame: _draft.frame,
                          aspect: _draft.aspect,
                          onMove: _setOverlay,
                        ),
                      ],
                    ),
                    _Group(
                      title: 'SHAPE',
                      subtitle: 'Where the finished spin will be posted.',
                      icon: Icons.aspect_ratio_rounded,
                      accent: SpinColors.mint,
                      children: [
                        _ChipRow<AspectPreset>(
                          items: AspectPreset.all,
                          labelFor: (preset) => preset.label,
                          selected: _draft.aspect,
                          onSelect: (preset) => setState(
                            () => _draft = _draft.copyWith(aspectId: preset.id),
                          ),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'LENGTH',
                      subtitle: 'How long each guest gets in the spotlight.',
                      icon: Icons.timer_outlined,
                      accent: SpinColors.spark,
                      children: [
                        _ChipRow<Object?>(
                          items: [null, ...kLengthChoiceSeconds],
                          labelFor: (seconds) =>
                              seconds == null ? 'MANUAL' : '${seconds}s',
                          selected: _draft.targetSeconds,
                          onSelect: (seconds) => setState(
                            () => _draft = _draft.copyWith(
                              targetSeconds: seconds,
                            ),
                          ),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'CAMERA',
                      subtitle:
                          'Changing quality or lens restarts the preview.',
                      icon: Icons.videocam_rounded,
                      accent: SpinColors.emerald,
                      children: [
                        _ChipRow<ResolutionPreset>(
                          items: CaptureService.qualityPresets,
                          labelFor: _qualityLabel,
                          selected: _draft.quality,
                          onSelect: (preset) => setState(
                            () => _draft = _draft.copyWith(quality: preset),
                          ),
                        ),
                        const SizedBox(height: 8),
                        _ChipRow<bool>(
                          items: const [true, false],
                          labelFor: (front) => front ? 'FRONT' : 'BACK',
                          selected: _draft.preferFrontCamera,
                          onSelect: (front) => setState(
                            () => _draft = _draft.copyWith(
                              preferFrontCamera: front,
                            ),
                          ),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'DEFAULT SPIN',
                      subtitle:
                          'Each guest can still change this while trimming.',
                      icon: Icons.auto_awesome_rounded,
                      accent: SpinColors.lime,
                      children: [
                        EffectPicker(
                          catalogue: [
                            ...kDefaultEffectCatalog,
                            ..._draft.motionTemplates.map(
                              (template) => template.option,
                            ),
                          ],
                          selection: _draft.captureSetup.effectsOrDefault,
                          onChanged: (next) => setState(() {
                            final motion = next[EffectCategory.motion];
                            if (motion != null) {
                              _draft = _draft.copyWith(
                                motionEffectId: motion.id,
                              );
                            }
                          }),
                        ),
                        Row(
                          children: [
                            TextButton.icon(
                              onPressed: () => unawaited(_saveMotion()),
                              icon: const Icon(Icons.bookmark_add_outlined),
                              label: Text(
                                _draft.motionTemplates.any(
                                      (template) =>
                                          template.id == _draft.motionEffectId,
                                    )
                                    ? 'UPDATE MOTION'
                                    : 'SAVE MOTION',
                              ),
                            ),
                            const Spacer(),
                            if (_draft.motionTemplates.any(
                              (template) =>
                                  template.id == _draft.motionEffectId,
                            ))
                              IconButton(
                                tooltip: 'Delete saved motion',
                                onPressed: () =>
                                    _deleteMotion(_draft.motionEffectId),
                                icon: const Icon(Icons.delete_outline),
                              ),
                          ],
                        ),
                      ],
                    ),
                    _Group(
                      title: 'DYNAMIC MOTION',
                      subtitle:
                          'Build one authored spin for the whole night. Every '
                          'guest inherits it and can still edit their own.',
                      icon: Icons.movie_filter_rounded,
                      accent: SpinColors.coral,
                      children: [
                        _EventSequenceCard(
                          sequence: _draft.motionSequence,
                          onEdit: () => unawaited(_editSequence()),
                          onClear: _draft.motionSequence == null
                              ? null
                              : _clearSequence,
                        ),
                        if (_draft.sequencePresets.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final preset in _draft.sequencePresets)
                                InputChip(
                                  label: Text(preset.name.toUpperCase()),
                                  onDeleted: () =>
                                      _deleteSequencePreset(preset.id),
                                  deleteIcon: const Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                  ),
                                  backgroundColor: SpinColors.surfaceAlt,
                                  side: const BorderSide(
                                    color: SpinColors.outline,
                                  ),
                                  labelStyle: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.7,
                                    color: SpinColors.textDim,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            _StartBar(summary: summary, onStart: _startEvent),
          ],
        ),
      ),
    );
  }

  static String _qualityLabel(ResolutionPreset preset) => switch (preset) {
    ResolutionPreset.ultraHigh => 'UHD',
    ResolutionPreset.veryHigh => 'FHD',
    ResolutionPreset.high => 'HD',
    ResolutionPreset.medium => 'SD',
    ResolutionPreset.low => 'SD 240',
    ResolutionPreset.max => 'MAX',
  };
}

/// A stand-in for tonight's footage with the logo painted where the encoder
/// will put it.
///
/// This is the whole reason the placement controls exist: the operator has to
/// see the corner the mark lands in before the first guest arrives. It reuses
/// [OverlayLayer], so it cannot drift from what renders, and shows the border
/// too because the two layers sit on top of each other.
class _PlacementPreview extends StatefulWidget {
  const _PlacementPreview({
    required this.overlay,
    required this.frame,
    required this.aspect,
    required this.onMove,
  });

  final OverlayStyle overlay;
  final FrameStyle frame;
  final AspectPreset aspect;
  final ValueChanged<OverlayStyle> onMove;

  @override
  State<_PlacementPreview> createState() => _PlacementPreviewState();
}

class _PlacementPreviewState extends State<_PlacementPreview> {
  Offset? _dragStart;
  Offset? _dragOrigin;
  Offset? _dragPosition;

  static const double _height = 190;

  @override
  Widget build(BuildContext context) {
    final box = SizedBox(
      height: _height,
      width: _height * widget.aspect.ratio,
      child: const ColoredBox(color: Color(0xFF23262D)),
    );
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.frame.isNone
              ? const Color(0xFF23262D)
              : widget.frame.color,
          border: Border.all(color: Colors.white12),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            void start(DragStartDetails details) {
              if (widget.overlay.isNone) return;
              final origin = widget.overlay.position(
                size.width.round(),
                size.height.round(),
              );
              setState(() {
                _dragStart = details.localPosition;
                _dragOrigin = Offset(origin.x.toDouble(), origin.y.toDouble());
                _dragPosition = _dragOrigin;
              });
            }

            void update(DragUpdateDetails details) {
              final start = _dragStart;
              final origin = _dragOrigin;
              if (start == null || origin == null) return;
              final image = widget.overlay.geometry(
                size.width.round(),
                size.height.round(),
              );
              final next = origin + details.localPosition - start;
              setState(
                () => _dragPosition = Offset(
                  next.dx.clamp(0.0, size.width - image.imgW).toDouble(),
                  next.dy.clamp(0.0, size.height - image.imgH).toDouble(),
                ),
              );
            }

            void end(DragEndDetails details) {
              final position = _dragPosition;
              if (position != null) {
                widget.onMove(
                  widget.overlay.moveTo(
                    position.dx.round(),
                    position.dy.round(),
                    size.width.round(),
                    size.height.round(),
                  ),
                );
              }
              setState(() {
                _dragStart = null;
                _dragOrigin = null;
                _dragPosition = null;
              });
            }

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: widget.overlay.isNone ? null : start,
              onPanUpdate: widget.overlay.isNone ? null : update,
              onPanEnd: widget.overlay.isNone ? null : end,
              onPanCancel: () => setState(() {
                _dragStart = null;
                _dragOrigin = null;
                _dragPosition = null;
              }),
              child: OverlayLayer(
                overlay: widget.overlay,
                footage: box,
                positionOverride: _dragPosition,
                showSafeArea: _dragPosition != null,
                placeholder: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    'No banner yet — add one to place it here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TrimNameDialog extends StatefulWidget {
  const _TrimNameDialog({
    required this.title,
    required this.initialLabel,
    this.fieldLabel = 'Trim name',
  });

  final String title;
  final String initialLabel;
  final String fieldLabel;

  @override
  State<_TrimNameDialog> createState() => _TrimNameDialogState();
}

class _TrimNameDialogState extends State<_TrimNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialLabel,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: InputDecoration(labelText: widget.fieldLabel),
      onSubmitted: (value) => Navigator.pop(context, value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}

class _EventSequenceCard extends StatelessWidget {
  const _EventSequenceCard({
    required this.sequence,
    required this.onEdit,
    required this.onClear,
  });

  final MotionSequence? sequence;
  final VoidCallback onEdit;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final active = sequence;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        gradient: SpinColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active == null ? SpinColors.outline : SpinColors.lime,
          width: active == null ? 1 : 1.4,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.auto_awesome_motion_rounded,
            size: 20,
            color: active == null ? SpinColors.textDim : SpinColors.lime,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  active == null ? 'QUICK-PICK SPIN' : 'CUSTOM ROUTINE',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w900,
                    color: active == null
                        ? SpinColors.textDim
                        : SpinColors.lime,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  active?.summary ??
                      'Guests use the default spin below. Build a routine to '
                          'give the night its own signature.',
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.25,
                    color: SpinColors.text,
                  ),
                ),
              ],
            ),
          ),
          if (onClear != null)
            IconButton(
              tooltip: 'Clear routine',
              visualDensity: VisualDensity.compact,
              onPressed: onClear,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          TextButton(
            onPressed: onEdit,
            child: Text(active == null ? 'BUILD' : 'EDIT'),
          ),
        ],
      ),
    );
  }
}

/// A friendly card around one part of the event plan. The icon and accent make
/// the sheet scannable at a glance; the title keeps the same words the rest of
/// the app already uses.
class _Group extends StatelessWidget {
  const _Group({
    required this.title,
    required this.icon,
    required this.accent,
    required this.children,
    this.subtitle,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Color accent;
  final List<Widget> children;

  /// Zero for panels that already inset their own rows.
  final EdgeInsets contentPadding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Container(
      decoration: BoxDecoration(
        gradient: SpinColors.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: SpinColors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accent.withValues(alpha: 0.30)),
                  ),
                  child: Icon(icon, size: 19, color: accent),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 11,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.w900,
                          color: SpinColors.text,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            color: SpinColors.textDim,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.only(
              left: contentPadding.left,
              right: contentPadding.right,
              bottom: 14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    ),
  );
}

class _ChipRow<T> extends StatelessWidget {
  const _ChipRow({
    required this.items,
    required this.labelFor,
    required this.selected,
    required this.onSelect,
  });

  final List<T> items;
  final String Function(T) labelFor;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final item in items)
        ChoiceChip(
          label: Text(labelFor(item)),
          selected: item == selected,
          onSelected: (_) => onSelect(item),
          backgroundColor: SpinColors.surfaceHigh,
          selectedColor: SpinColors.lime,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          labelStyle: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: item == selected ? SpinColors.ink : SpinColors.textDim,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: item == selected ? SpinColors.lime : SpinColors.outline,
            ),
          ),
        ),
    ],
  );
}

/// A ready-made event look: one tap sets the frame, shape and clip length.
///
/// The sheet is long because a booth has a lot of options, but almost nobody
/// wants to make every choice. These presets are the short path: a birthday
/// host can tap once and press START EVENT.
class _EventPreset {
  const _EventPreset({
    required this.emoji,
    required this.label,
    required this.defaultName,
    required this.frameId,
    required this.aspectId,
    required this.seconds,
  });

  final String emoji;
  final String label;
  final String defaultName;
  final String frameId;
  final String aspectId;
  final int seconds;
}

const _eventPresets = [
  _EventPreset(
    emoji: '🎂',
    label: 'Birthday',
    defaultName: 'Birthday',
    frameId: 'gold',
    aspectId: '9:16',
    seconds: 12,
  ),
  _EventPreset(
    emoji: '💍',
    label: 'Wedding',
    defaultName: 'Wedding',
    frameId: 'rose',
    aspectId: '4:5',
    seconds: 15,
  ),
  _EventPreset(
    emoji: '🎉',
    label: 'Party',
    defaultName: 'Party',
    frameId: 'neon',
    aspectId: '9:16',
    seconds: 12,
  ),
  _EventPreset(
    emoji: '🎓',
    label: 'Graduation',
    defaultName: 'Graduation',
    frameId: 'white',
    aspectId: '9:16',
    seconds: 12,
  ),
  _EventPreset(
    emoji: '🥂',
    label: 'Celebration',
    defaultName: 'Celebration',
    frameId: 'gold',
    aspectId: '1:1',
    seconds: 12,
  ),
];

/// The colourful welcome at the top of the setup sheet.
class _SetupHero extends StatelessWidget {
  const _SetupHero({required this.activePreset, required this.onPreset});

  final String? activePreset;
  final ValueChanged<_EventPreset> onPreset;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: Container(
      decoration: const BoxDecoration(gradient: SpinColors.dusk),
      child: Stack(
        children: [
          Positioned(right: -58, top: -74, child: _ring(196, 0.16)),
          Positioned(right: 22, top: -42, child: _ring(128, 0.11)),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        gradient: SpinColors.celebration,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: const Icon(
                        Icons.auto_awesome_rounded,
                        size: 16,
                        color: SpinColors.ink,
                      ),
                    ),
                    const SizedBox(width: 9),
                    const Text(
                      'NEW CELEBRATION',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w800,
                        color: SpinColors.emerald,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'Set the vibe.\nWe handle the rest.',
                  style: TextStyle(
                    fontSize: 25,
                    height: 1.04,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                    color: SpinColors.text,
                  ),
                ),
                const SizedBox(height: 7),
                const Text(
                  'Pick a look, add a song, and every guest walks away with '
                  'the same celebration. The defaults are already ready.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: Color(0xFFD0D5E9),
                  ),
                ),
                const SizedBox(height: 15),
                const Text(
                  'START FROM A LOOK',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.3,
                    fontWeight: FontWeight.w800,
                    color: SpinColors.textFaint,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final preset in _eventPresets) ...[
                        _PresetChip(
                          preset: preset,
                          selected: preset.label == activePreset,
                          onTap: () => onPreset(preset),
                        ),
                        if (preset != _eventPresets.last)
                          const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  static Widget _ring(double size, double alpha) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white.withValues(alpha: alpha)),
    ),
  );
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final _EventPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? SpinColors.ink : SpinColors.text;
    return Material(
      color: selected ? SpinColors.lime : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? SpinColors.lime
                  : Colors.white.withValues(alpha: 0.14),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(preset.emoji, style: const TextStyle(fontSize: 15)),
              const SizedBox(width: 6),
              Text(
                preset.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The pinned bottom bar: a one-line summary of the plan plus the bright,
/// impossible-to-miss start action.
class _StartBar extends StatelessWidget {
  const _StartBar({required this.summary, required this.onStart});

  final String summary;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        summary,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 10,
          letterSpacing: 0.4,
          color: SpinColors.textDim,
        ),
      ),
      const SizedBox(height: 8),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: SpinColors.celebration,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: SpinColors.lime.withValues(alpha: 0.25),
              blurRadius: 22,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            onTap: onStart,
            borderRadius: BorderRadius.circular(18),
            child: const SizedBox(
              height: 56,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.play_arrow_rounded,
                    size: 22,
                    color: SpinColors.ink,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'START EVENT',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                      color: SpinColors.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
