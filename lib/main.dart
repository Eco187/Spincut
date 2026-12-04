import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'capture/capture_screen.dart';
import 'capture/capture_setup.dart';
import 'edit_plan/clip_metadata.dart';
import 'session/event_operations_screen.dart';
import 'session/event_screen.dart';
import 'session/spin_event.dart';
import 'storage/display_path.dart';
import 'storage/video_import.dart';
import 'session/guest_sheet.dart';
import 'session/session.dart';
import 'session/session_gallery_screen.dart';
import 'ui/screens/editor_screen.dart';
import 'ui/theme/spin_theme.dart';
import 'ui/widgets/celebration_backdrop.dart';

void main() {
  runApp(const SpinCutApp());
}

class SpinCutApp extends StatelessWidget {
  const SpinCutApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpinCut',
      debugShowCheckedModeBanner: false,
      theme: buildSpinTheme(),
      home: const SpinCutHomeScreen(),
    );
  }
}

class SpinCutHomeScreen extends StatefulWidget {
  const SpinCutHomeScreen({
    super.key,
    this.pickVideo,
    this.clipsPath,
    this.probeVideo,
    this.sessions,
    this.events,
    this.openEditor,
    this.videoImports,
  });

  final VideoPick? pickVideo;
  final Future<String> Function()? clipsPath;
  final Future<ClipMetadata> Function(String path)? probeVideo;
  final SessionStore? sessions;
  final EventStore? events;
  final VideoImportService? videoImports;
  final Future<File?> Function(
    BuildContext context, {
    required String clipPath,
    required CaptureSetup setup,
    SessionStore? store,
    String? sessionId,
  })?
  openEditor;

  @override
  State<SpinCutHomeScreen> createState() => _SpinCutHomeScreenState();
}

class _SpinCutHomeScreenState extends State<SpinCutHomeScreen> {
  late final SessionStore _sessions = widget.sessions ?? SessionStore();
  late final EventStore _events = widget.events ?? EventStore();
  late final VideoImportService _videoImports =
      widget.videoImports ??
      VideoImportService(
        pick: widget.pickVideo,
        clipsDirectory: widget.clipsPath,
      );

  String? _lastClipPath;
  String? _lastSessionId;
  ClipMetadata? _lastMetadata;
  bool _importing = false;

  /// The look the next guest inherits. Owned by the event, not by a per-clip
  /// sheet, so recording a party is record-record-record with no setup between.
  CaptureSetup _setup = const CaptureSetup();

  /// The last clip keeps its own setup so re-opening it re-renders what was in
  /// force when it was recorded rather than the event's current draft.
  CaptureSetup _lastSetup = const CaptureSetup();

  @override
  void initState() {
    super.initState();
    unawaited(_sessions.load());
    unawaited(_events.load().then((_) => _applyEvent()));
  }

  /// Points the recording setup at the running event, if one has been planned.
  void _applyEvent() {
    final event = _events.current;
    if (event == null) return;
    setState(() => _setup = event.captureSetup);
  }

  Future<void> _newEvent() async {
    final seed = _events.draft.copyWith(
      id: EventStore.newEventId(),
      createdAt: DateTime.now(),
    );
    final planned = await openEventSetup(context, seed);
    if (!mounted || planned == null) return;
    _events.start(planned);
    setState(() => _setup = planned.captureSetup);
  }

  Future<void> _editEvent() async {
    final running = _events.current;
    if (running == null) {
      await _newEvent();
      return;
    }
    final planned = await openEventSetup(context, running);
    if (!mounted || planned == null) return;
    _events.start(planned);
    setState(() => _setup = planned.captureSetup);
  }

  Future<void> _record() async {
    // A booth cannot record into an unplanned night: without an event there is
    // no song or border to inherit, so the plan comes first.
    if (!_events.hasEvent) {
      await _newEvent();
      if (!mounted) return;
      if (!_events.hasEvent) return;
    }

    // Guest next: the number is the delivery address, and the session has to
    // exist before a clip can be filed under it.
    final session = await openGuestSheet(context, _sessions);
    if (!mounted || session == null) return;

    // No per-clip setup sheet — music, frame and shape came from the event, and
    // the sensor settings were settled when it was planned.
    final result = await openRecorder(context, _setup);
    if (!mounted || result == null) return;
    _sessions.addClip(session.id, result.clipPath);
    setState(() {
      _lastClipPath = result.clipPath;
      _lastSetup = result.setup;
      _lastSessionId = session.id;
      _lastMetadata = result.metadata;
    });
    // The effect was chosen while framing, so go straight to the spin instead of
    // leaving the user on a panel that asks them to start it.
    await _openEditor(result.clipPath, result.setup, sessionId: session.id);
  }

  Future<void> _importVideo() async {
    if (_importing) return;
    final selected = await _videoImports.pickFile();
    if (!mounted || selected == null) return;

    if (!_events.hasEvent) {
      await _newEvent();
      if (!mounted || !_events.hasEvent) return;
    }
    final session = await openGuestSheet(context, _sessions);
    if (!mounted || session == null) return;

    setState(() => _importing = true);
    String? importedPath;
    try {
      importedPath = await _videoImports.copy(selected);
      final metadata = await (widget.probeVideo ?? probeClip)(importedPath);
      if (!mounted) {
        await File(importedPath).delete();
        return;
      }
      _sessions.addClip(session.id, importedPath);
      setState(() {
        _lastClipPath = importedPath;
        _lastSetup = _setup;
        _lastSessionId = session.id;
        _lastMetadata = metadata;
      });
      await _openEditor(importedPath, _setup, sessionId: session.id);
    } on Object catch (error) {
      if (importedPath != null) {
        _sessions.removeClip(session.id, importedPath);
        try {
          await File(importedPath).delete();
        } on FileSystemException {
          // The copy may already have been removed.
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not import video: $error')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _edit() async {
    final path = _lastClipPath;
    if (path == null) return;
    await _openEditor(path, _lastSetup, sessionId: _lastSessionId);
  }

  Future<void> _openEditor(
    String path,
    CaptureSetup setup, {
    String? sessionId,
  }) async {
    final id = sessionId ?? _sessions.active?.id;
    final output = await (widget.openEditor ?? openEditor)(
      context,
      clipPath: path,
      setup: setup,
      store: _sessions,
      sessionId: id,
    );
    if (!mounted || output == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Rendered ${displayName(output.path)}')),
    );
  }

  Future<void> _openOperations() async {
    await openEventOperations(context, events: _events, sessions: _sessions);
    if (!mounted || _lastSessionId == null) return;
    final remains = _sessions.sessions.any((s) => s.id == _lastSessionId);
    if (remains) return;
    setState(() {
      _lastClipPath = null;
      _lastSessionId = null;
      _lastMetadata = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = _sessions.active;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'SPINCUT',
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2.5),
        ),
        actions: [
          IconButton(
            tooltip: 'Event operations',
            onPressed: _openOperations,
            icon: const Icon(Icons.inventory_2_outlined),
          ),
          IconButton(
            tooltip: 'Gallery',
            onPressed: () => openSessionGallery(context, _sessions),
            icon: const Icon(Icons.video_library_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: CelebrationBackdrop(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'SPIN • LOOP • CELEBRATE',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 2.2,
                    fontWeight: FontWeight.w900,
                    color: SpinColors.mint,
                  ),
                ),
                const SizedBox(height: 8),
                ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (bounds) =>
                      SpinColors.celebration.createShader(bounds),
                  child: const Text(
                    'MAKE EVERY SPIN\nA MOMENT.',
                    style: TextStyle(
                      fontSize: 32,
                      height: 1.05,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Record. Loop. Send.',
                  style: TextStyle(color: SpinColors.textDim),
                ),
                const SizedBox(height: 14),
                ListenableBuilder(
                  listenable: _events,
                  builder: (_, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _EventChip(event: _events.current, onPlan: _editEvent),
                      const SizedBox(height: 10),
                      ListenableBuilder(
                        listenable: _sessions,
                        builder: (_, _) => _GuestChip(session: active),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: SpinColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: SpinColors.outline),
                    ),
                    child: _StudioPanel(
                      clipPath: _lastClipPath,
                      metadata: _lastMetadata,
                      onEdit: _edit,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _CelebrationButton(
                  onPressed: _importing ? null : _record,
                  icon: Icons.fiber_manual_record,
                  label: 'NEW GUEST',
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _importing ? null : _importVideo,
                  icon: _importing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.video_file_outlined),
                  label: Text(_importing ? 'IMPORTING…' : 'IMPORT VIDEO'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: SpinColors.lime,
                    side: const BorderSide(color: SpinColors.outline),
                    textStyle: const TextStyle(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _importing ? null : _newEvent,
                  icon: const Icon(Icons.event_rounded),
                  label: const Text('NEW EVENT'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: SpinColors.lime,
                    side: const BorderSide(color: SpinColors.outline),
                    textStyle: const TextStyle(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'DYNAMIC MOTION • SAVE OR OPEN WHATSAPP FROM THE FINISHED SPIN',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.1,
                    color: SpinColors.textFaint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What tonight's clips will inherit, with a way to change it without recording.
///
/// Visible on purpose: an operator who cannot see the song and border is left
/// guessing what the next spin will look like.
class _EventChip extends StatelessWidget {
  const _EventChip({required this.event, required this.onPlan});

  final SpinEvent? event;
  final Future<void> Function() onPlan;

  @override
  Widget build(BuildContext context) {
    final running = event;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onPlan,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: SpinColors.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: SpinColors.outline),
        ),
        child: Row(
          children: [
            _ChipBadge(
              icon: Icons.auto_awesome_rounded,
              accent: running == null ? SpinColors.textFaint : SpinColors.lime,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                running == null
                    ? 'No event planned yet - tap to pick music, frame and shape'
                    : '${running.name}   ${_look(running)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Icon(
              Icons.edit_outlined,
              size: 16,
              color: SpinColors.textFaint,
            ),
          ],
        ),
      ),
    );
  }

  static String _look(SpinEvent event) => [
    event.hasMusic ? displayName(event.musicPath) : 'no music',
    event.frame.isNone ? 'no frame' : event.frame.label,
    event.aspect.label,
  ].join(' · ');
}

/// Who is next in front of the rig, with a way to change it without recording.
class _GuestChip extends StatelessWidget {
  const _GuestChip({required this.session});

  final SpinSession? session;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: () async {
      final store = context
          .findAncestorStateOfType<_SpinCutHomeScreenState>()
          ?._sessions;
      if (store == null) return;
      await openGuestSheet(context, store, existing: session);
    },
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: SpinColors.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: SpinColors.outline),
      ),
      child: Row(
        children: [
          _ChipBadge(
            icon: Icons.person_rounded,
            accent: session == null ? SpinColors.textFaint : SpinColors.mint,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              session == null
                  ? 'No guest yet - tap to add a number'
                  : _label(session!),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          const Icon(
            Icons.edit_outlined,
            size: 16,
            color: SpinColors.textFaint,
          ),
        ],
      ),
    ),
  );

  /// A guest with no name is labelled by their number, so repeating the number
  /// beside it just reads like a glitch.
  static String _label(SpinSession session) =>
      session.displayLabel == session.phone
      ? session.displayLabel
      : '${session.displayLabel}   ${session.phone}';
}

/// A small tinted tile that gives the home-screen summary rows a little colour
/// without turning them into buttons of their own.
class _ChipBadge extends StatelessWidget {
  const _ChipBadge({required this.icon, required this.accent});

  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 34,
    decoration: BoxDecoration(
      color: accent.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(11),
      border: Border.all(color: accent.withValues(alpha: 0.24)),
    ),
    child: Icon(icon, size: 18, color: accent),
  );
}

class _StudioPanel extends StatelessWidget {
  const _StudioPanel({
    required this.clipPath,
    required this.metadata,
    required this.onEdit,
  });

  final String? clipPath;
  final ClipMetadata? metadata;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final path = clipPath;

    // The panel is a bounded Expanded child, so in landscape its height drops
    // well below the content's natural size. SingleChildScrollView keeps the
    // placeholder reachable instead of overflowing; Center falls back to the
    // old centred look whenever there is room.
    Widget viewport(List<Widget> children) => Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );

    if (path == null) {
      return viewport(const [
        Icon(Icons.loop_rounded, size: 76, color: SpinColors.lime),
        SizedBox(height: 14),
        Text(
          'BOOMERANG STUDIO',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
        SizedBox(height: 8),
        Text('Your forward + reverse loop starts here.'),
      ]);
    }

    return Padding(
      padding: const EdgeInsets.all(18),
      child: viewport([
        Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: SpinColors.lime),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'CLIP READY',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          displayName(path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: SpinColors.textDim, fontSize: 12),
        ),
        if (metadata != null &&
            metadata!.width > 0 &&
            metadata!.height > 0) ...[
          const SizedBox(height: 4),
          Text(
            'SOURCE ${metadata!.width}×${metadata!.height} · ${(metadata!.durationMs / 1000).toStringAsFixed(1)}s',
            style: const TextStyle(color: SpinColors.textFaint, fontSize: 11),
          ),
        ],
        const SizedBox(height: 14),
        _CelebrationButton(
          onPressed: onEdit,
          icon: Icons.tune_rounded,
          label: 'TRIM & SPIN',
          height: 48,
        ),
      ]),
    );
  }
}

/// The one action that matters on a screen, rendered as a piece of the
/// celebration rather than a flat button: a lime-to-emerald gradient with a
/// soft glow, so the primary action reads as lit from within.
class _CelebrationButton extends StatelessWidget {
  const _CelebrationButton({
    required this.onPressed,
    required this.icon,
    required this.label,
    this.height = 58,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String label;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: enabled ? SpinColors.celebration : null,
        color: enabled ? null : SpinColors.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        boxShadow: enabled
            ? [
                BoxShadow(
                  color: SpinColors.mint.withValues(alpha: 0.35),
                  blurRadius: 24,
                  spreadRadius: 1,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: height,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: enabled ? SpinColors.ink : SpinColors.textFaint,
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    fontSize: 14,
                    color: enabled ? SpinColors.ink : SpinColors.textFaint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
