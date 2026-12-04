import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../edit_plan/motion_sequence.dart';
import '../theme/spin_theme.dart';

/// Opens the Dynamic Motion Sequence builder and returns the edited routine,
/// or null when the user backs out.
///
/// [availableMs] is the length of the current trim selection, used to warn when
/// the routine would need more source footage than the clip has. [fps] turns
/// the phase durations into frames for that comparison.
Future<MotionSequence?> showMotionSequenceSheet(
  BuildContext context, {
  MotionSequence? initial,
  int? availableMs,
  double fps = 30,
  List<MotionPreset> presets = const [],
  SaveMotionPreset? onSavePreset,
}) => showModalBottomSheet<MotionSequence>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (_) => MotionSequenceSheet(
    initial: initial ?? kSmoothSequence,
    availableMs: availableMs,
    fps: fps,
    presets: presets,
    onSavePreset: onSavePreset,
  ),
);

/// Persists a named routine; the event screen owns the storage.
typedef SaveMotionPreset =
    void Function(String name, MotionSequence sequence);

/// Builds one authored spin: up to five phases, each independently timed and
/// directed, plus the style that decides how hard the joins hit.
class MotionSequenceSheet extends StatefulWidget {
  const MotionSequenceSheet({
    super.key,
    required this.initial,
    this.availableMs,
    this.fps = 30,
    this.presets = const [],
    this.onSavePreset,
  });

  final MotionSequence initial;

  /// Source footage on hand, or null when the caller cannot measure it.
  final int? availableMs;
  final double fps;

  /// Named routines the booth already saved.
  final List<MotionPreset> presets;

  /// Called when the user saves the current routine as a preset. Null hides the
  /// action, which is what the per-guest editor wants.
  final SaveMotionPreset? onSavePreset;

  @override
  State<MotionSequenceSheet> createState() => _MotionSequenceSheetState();
}

class _MotionSequenceSheetState extends State<MotionSequenceSheet> {
  late final List<MotionPhase> _phases = List.of(widget.initial.phases);

  /// Stable keys for the reorderable list. Phases have no identity of their own,
  /// so duplicating one would otherwise create two widgets with the same value
  /// key and crash the list.
  late final List<Object> _phaseKeys = [
    for (var i = 0; i < widget.initial.phases.length; i++) Object(),
  ];

  late MotionStyle _style = widget.initial.style;
  late double _intensity = widget.initial.intensity;

  /// Presets added from inside the sheet, so a save shows up immediately even
  /// though the parent's list only updates on the next open.
  late final List<MotionPreset> _presets = List.of(widget.presets);

  MotionSequence get _sequence => MotionSequence(
    phases: List.unmodifiable(_phases),
    style: _style,
    intensity: _intensity,
  );

  void _setPhase(int index, MotionPhase phase) {
    setState(() => _phases[index] = phase);
  }

  /// Rebuilds the phase list and the parallel key list together, so the
  /// reorderable list keeps a unique key per row.
  void _replacePhases(MotionSequence sequence) {
    setState(() {
      _phases
        ..clear()
        ..addAll(sequence.phases);
      _phaseKeys
        ..clear()
        ..addAll(List.generate(sequence.phases.length, (_) => Object()));
      _style = sequence.style;
      _intensity = sequence.intensity;
    });
  }

  void _addPhase() {
    if (_phases.length >= MotionSequence.maxPhases) return;
    final previous = _phases.isEmpty ? false : _phases.last.reverse;
    _add(MotionPhase(reverse: !previous, durationMs: 2000));
  }

  void _addHold() {
    if (_phases.length >= MotionSequence.maxPhases) return;
    _add(const MotionPhase(reverse: false, durationMs: 1000, hold: true));
  }

  void _add(MotionPhase phase) {
    setState(() {
      _phases.add(phase);
      _phaseKeys.add(Object());
    });
  }

  void _duplicate(int index) {
    if (_phases.length >= MotionSequence.maxPhases) return;
    HapticFeedback.selectionClick();
    setState(() {
      _phases.insert(index + 1, _phases[index]);
      _phaseKeys.insert(index + 1, Object());
    });
  }

  void _removePhase(int index) {
    if (_phases.length <= 1) return;
    setState(() {
      _phases.removeAt(index);
      _phaseKeys.removeAt(index);
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    if (newIndex == oldIndex) return;
    HapticFeedback.selectionClick();
    setState(() {
      final phase = _phases.removeAt(oldIndex);
      _phases.insert(newIndex, phase);
      final key = _phaseKeys.removeAt(oldIndex);
      _phaseKeys.insert(newIndex, key);
    });
  }

  /// Shrinks every phase proportionally until the routine fits the selection.
  void _autoFit() {
    final available = widget.availableMs;
    if (available == null || available <= 0) return;
    final fitted = _sequence.fittedTo(available, widget.fps);
    if (identical(fitted, _sequence)) return;
    setState(() {
      _phases
        ..clear()
        ..addAll(fitted.phases);
      _style = fitted.style;
      _intensity = fitted.intensity;
    });
  }

  Future<void> _savePreset() async {
    final onSave = widget.onSavePreset;
    if (onSave == null) return;
    final controller = TextEditingController(
      text: '${_sequence.styleLabel} drop',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save this routine'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Preset name',
            hintText: 'My Drop',
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('CANCEL'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('SAVE'),
          ),
        ],
      ),
    );
    controller.dispose();
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    onSave(trimmed, _sequence);
    setState(() {
      _presets.add(
        MotionPreset(
          id: 'local_${DateTime.now().microsecondsSinceEpoch}',
          name: trimmed,
          sequence: _sequence,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final sequence = _sequence;
    final error = sequence.validationError;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final availableMs = widget.availableMs;
    final requiredMs = sequence.requiredSourceMs(widget.fps);
    final overBudget =
        availableMs != null && availableMs > 0 && requiredMs > availableMs;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.92,
      ),
      decoration: const BoxDecoration(
        color: SpinColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(top: BorderSide(color: SpinColors.outline)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: SpinColors.textFaint,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'MOTION SEQUENCE',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.4,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Arrange the spin. SpinCut handles the joins.',
                          style: TextStyle(
                            fontSize: 12,
                            color: SpinColors.textDim,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SequenceStrip(sequence: sequence),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const _SectionLabel('QUICK START'),
                        const Spacer(),
                        if (widget.onSavePreset != null)
                          TextButton.icon(
                            onPressed: _savePreset,
                            icon: const Icon(
                              Icons.bookmark_add_outlined,
                              size: 16,
                            ),
                            label: const Text('SAVE AS PRESET'),
                            style: TextButton.styleFrom(
                              foregroundColor: SpinColors.mint,
                              visualDensity: VisualDensity.compact,
                              textStyle: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in kSequencePresets)
                          _PresetChip(
                            label: motionStyleSpec(preset.style).label,
                            selected: sequence == preset,
                            onTap: () => _replacePhases(preset),
                          ),
                        for (final preset in _presets)
                          _PresetChip(
                            label: preset.name,
                            selected: sequence == preset.sequence,
                            onTap: () => _replacePhases(preset.sequence),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _SectionLabel('STYLE'),
                    const SizedBox(height: 8),
                    _StyleRow(
                      selected: _style,
                      onChanged: (style) => setState(() => _style = style),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const _SectionLabel('TRANSITION'),
                        const Spacer(),
                        Text(
                          '${(_intensity * 100).round()}%',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: SpinColors.lime,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: _intensity,
                      onChanged: (value) => setState(() => _intensity = value),
                      divisions: 20,
                      semanticFormatterCallback: (value) =>
                          '${(value * 100).round()} percent',
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const _SectionLabel('PHASES'),
                        const Spacer(),
                        Text(
                          '${_phases.length}/${MotionSequence.maxPhases}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: SpinColors.textFaint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ReorderableListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      itemCount: _phases.length,
                      onReorderItem: _reorder,
                      itemBuilder: (context, i) => Padding(
                        key: ValueKey<Object>(_phaseKeys[i]),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _PhaseRow(
                          index: i,
                          phase: _phases[i],
                          canRemove: _phases.length > 1,
                          dragHandle: ReorderableDragStartListener(
                            index: i,
                            child: const Icon(
                              Icons.drag_indicator_rounded,
                              size: 18,
                            ),
                          ),
                          onChanged: (phase) => _setPhase(i, phase),
                          onRemove: () => _removePhase(i),
                          onDuplicate: () => _duplicate(i),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed:
                                _phases.length >= MotionSequence.maxPhases
                                ? null
                                : _addPhase,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('ADD PHASE'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              foregroundColor: SpinColors.mint,
                              side: const BorderSide(
                                color: SpinColors.outline,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed:
                                _phases.length >= MotionSequence.maxPhases
                                ? null
                                : _addHold,
                            icon: const Icon(
                              Icons.pause_circle_outline_rounded,
                              size: 18,
                            ),
                            label: const Text('ADD FREEZE'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              foregroundColor: SpinColors.spark,
                              side: const BorderSide(
                                color: SpinColors.outline,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (overBudget) ...[
                      const SizedBox(height: 12),
                      _FootageWarning(
                        requiredMs: requiredMs,
                        availableMs: availableMs,
                        onFit: _autoFit,
                      ),
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 14),
                      _Notice(icon: Icons.info_outline_rounded, message: error),
                    ],
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: error == null
                          ? () => Navigator.of(context).pop(sequence)
                          : null,
                      icon: const Icon(Icons.bolt_rounded),
                      label: Text(
                        'APPLY  ·  ${(sequence.totalDurationMs / 1000).toStringAsFixed(1)}S',
                      ),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(54),
                        backgroundColor: SpinColors.lime,
                        foregroundColor: SpinColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 10,
      letterSpacing: 1.4,
      fontWeight: FontWeight.w900,
      color: SpinColors.textFaint,
    ),
  );
}

/// A saved or shipped routine, offered as a one-tap starting point.
class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: 'Preset $label',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? SpinColors.lime.withValues(alpha: 0.16)
              : SpinColors.surfaceAlt,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? SpinColors.lime : SpinColors.outline,
          ),
        ),
        child: Text(
          label.toUpperCase(),
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.7,
            color: selected ? SpinColors.lime : SpinColors.textDim,
          ),
        ),
      ),
    ),
  );
}

/// The three personalities, as cards rather than a dropdown: the tagline is the
/// only way to choose one, so it has to be readable.
class _StyleRow extends StatelessWidget {
  const _StyleRow({required this.selected, required this.onChanged});

  final MotionStyle selected;
  final ValueChanged<MotionStyle> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final style in MotionStyle.values) ...[
        Expanded(
          child: _StyleCard(
            style: style,
            selected: style == selected,
            onTap: () => onChanged(style),
          ),
        ),
        if (style != MotionStyle.values.last) const SizedBox(width: 8),
      ],
    ],
  );
}

/// A one-shot miniature of the join: the strip punches, blurs and flashes,
/// then settles. It animates only while its card is selected, so the builder
/// never leaves an endless ticker behind for widget tests to wait on.
class _JoinPreview extends StatelessWidget {
  const _JoinPreview({required this.spec, required this.active});

  final MotionStyleSpec spec;
  final bool active;

  @override
  Widget build(BuildContext context) {
    if (!active) return ExcludeSemantics(child: _frame(0));
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 720),
        curve: Curves.easeInOutCubic,
        builder: (context, t, _) => _frame(t),
      ),
    );
  }

  Widget _frame(double t) {
    final snap = spec.snap.clamp(0.1, 2.0);
    final wave = math.sin(math.pi * math.pow(t, snap).toDouble()).clamp(
      0.0,
      1.0,
    );
    final scale = 1 + spec.punch * 2.2 * wave;
    final sigma = spec.blurPx * 0.10 * wave;
    final flash = spec.flashMs > 0 ? (0.45 * wave).clamp(0.0, 0.45) : 0.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(7),
      child: SizedBox(
        height: 24,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Transform.scale(
              scale: scale,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: sigma,
                  sigmaY: sigma * 0.3,
                ),
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        SpinColors.emerald,
                        SpinColors.mint,
                        SpinColors.lime,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (flash > 0)
              Opacity(
                opacity: flash,
                child: const ColoredBox(color: Colors.white),
              ),
          ],
        ),
      ),
    );
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final MotionStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final spec = motionStyleSpec(style);
    return Semantics(
      selected: selected,
      button: true,
      label: '${spec.label}. ${spec.tagline}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
          decoration: BoxDecoration(
            gradient: selected ? SpinColors.celebration : null,
            color: selected ? null : SpinColors.surfaceAlt,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? SpinColors.lime : SpinColors.outline,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: SpinColors.lime.withValues(alpha: 0.24),
                      blurRadius: 18,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _iconFor(style),
                size: 20,
                color: selected ? SpinColors.ink : SpinColors.mint,
              ),
              const SizedBox(height: 8),
              _JoinPreview(spec: spec, active: selected),
              const SizedBox(height: 8),
              Text(
                spec.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: selected ? SpinColors.ink : SpinColors.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                spec.tagline,
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1.25,
                  color: selected
                      ? SpinColors.ink.withValues(alpha: 0.72)
                      : SpinColors.textDim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _iconFor(MotionStyle style) => switch (style) {
    MotionStyle.smoothFlow => Icons.air_rounded,
    MotionStyle.dynamicPulse => Icons.bolt_rounded,
    MotionStyle.partyImpact => Icons.celebration_rounded,
  };
}

class _PhaseRow extends StatelessWidget {
  const _PhaseRow({
    required this.index,
    required this.phase,
    required this.canRemove,
    required this.dragHandle,
    required this.onChanged,
    required this.onRemove,
    required this.onDuplicate,
  });

  final int index;
  final MotionPhase phase;
  final bool canRemove;
  final Widget dragHandle;
  final ValueChanged<MotionPhase> onChanged;
  final VoidCallback onRemove;
  final VoidCallback onDuplicate;

  @override
  Widget build(BuildContext context) {
    final seconds = phase.durationMs / 1000.0;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
      decoration: BoxDecoration(
        color: SpinColors.surfaceAlt,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: SpinColors.outline),
      ),
      child: Column(
        children: [
          Row(
            children: [
              dragHandle,
              const SizedBox(width: 4),
              _IndexBadge(index: index),
              const SizedBox(width: 8),
              _DirectionToggle(phase: phase, onChanged: onChanged),
              const Spacer(),
              Text(
                phase.hold
                    ? 'FREEZE'
                    : '${seconds.toStringAsFixed(1)}s',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: phase.hold ? SpinColors.spark : SpinColors.text,
                ),
              ),
              IconButton(
                tooltip: 'Duplicate phase ${index + 1}',
                visualDensity: VisualDensity.compact,
                onPressed: onDuplicate,
                icon: const Icon(Icons.copy_rounded, size: 17),
              ),
              IconButton(
                tooltip: 'Remove phase ${index + 1}',
                visualDensity: VisualDensity.compact,
                onPressed: canRemove ? onRemove : null,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
          Slider(
            value: phase.durationMs.toDouble(),
            min: MotionPhase.minDurationMs.toDouble(),
            max: MotionPhase.maxDurationMs.toDouble(),
            divisions:
                (MotionPhase.maxDurationMs - MotionPhase.minDurationMs) ~/ 100,
            label: '${seconds.toStringAsFixed(1)} s',
            onChanged: (value) => onChanged(
              phase.copyWith(durationMs: (value / 100).round() * 100),
            ),
          ),
        ],
      ),
    );
  }
}

class _IndexBadge extends StatelessWidget {
  const _IndexBadge({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: const BoxDecoration(
      color: SpinColors.surfaceHigh,
      shape: BoxShape.circle,
    ),
    child: Text(
      '${index + 1}',
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w900,
        color: SpinColors.textDim,
      ),
    ),
  );
}

class _DirectionToggle extends StatelessWidget {
  const _DirectionToggle({required this.phase, required this.onChanged});

  final MotionPhase phase;
  final ValueChanged<MotionPhase> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: SpinColors.ink,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: SpinColors.outline),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pill(
          label: 'F',
          active: !phase.hold && !phase.reverse,
          onTap: () => onChanged(phase.copyWith(reverse: false, hold: false)),
        ),
        _pill(
          label: 'R',
          active: !phase.hold && phase.reverse,
          onTap: () => onChanged(phase.copyWith(reverse: true, hold: false)),
        ),
        _pill(
          label: 'HOLD',
          active: phase.hold,
          onTap: () => onChanged(phase.copyWith(reverse: false, hold: true)),
        ),
      ],
    ),
  );

  Widget _pill({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(9),
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: active
            ? (phase.hold ? SpinColors.spark : SpinColors.lime)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
          color: active ? SpinColors.ink : SpinColors.textDim,
        ),
      ),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: SpinColors.spark.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: SpinColors.spark.withValues(alpha: 0.35)),
    ),
    child: Row(
      children: [
        Icon(icon, size: 16, color: SpinColors.spark),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 12, color: SpinColors.text),
          ),
        ),
      ],
    ),
  );
}

/// Honest footage math: the routine sweeps a span of source frames, and a
/// reverse leg retraces the leg before it, so the figure is not the sum of the
/// phase durations. AUTO-FIT scales the phases proportionally to make it fit.
class _FootageWarning extends StatelessWidget {
  const _FootageWarning({
    required this.requiredMs,
    required this.availableMs,
    required this.onFit,
  });

  final int requiredMs;
  final int availableMs;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
    decoration: BoxDecoration(
      color: SpinColors.spark.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: SpinColors.spark.withValues(alpha: 0.45)),
    ),
    child: Row(
      children: [
        const Icon(Icons.speed_rounded, size: 18, color: SpinColors.spark),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'NOT ENOUGH FOOTAGE',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w900,
                  color: SpinColors.spark,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Needs ${_seconds(requiredMs)}s · selection has '
                '${_seconds(availableMs)}s',
                style: const TextStyle(
                  fontSize: 12,
                  color: SpinColors.text,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          onPressed: onFit,
          style: OutlinedButton.styleFrom(
            foregroundColor: SpinColors.spark,
            side: const BorderSide(color: SpinColors.spark),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: const Text(
            'AUTO-FIT',
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900),
          ),
        ),
      ],
    ),
  );

  static String _seconds(int ms) => (ms / 1000).toStringAsFixed(1);
}

/// Proportional preview of the routine: width is time, colour is direction.
class _SequenceStrip extends StatelessWidget {
  const _SequenceStrip({required this.sequence});

  final MotionSequence sequence;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Sequence preview: ${sequence.pattern}',
    child: Container(
      height: 64,
      decoration: BoxDecoration(
        color: SpinColors.ink,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: SpinColors.outline),
      ),
      child: CustomPaint(
        painter: _SequenceStripPainter(sequence),
        size: const Size(double.infinity, 64),
      ),
    ),
  );
}

class _SequenceStripPainter extends CustomPainter {
  _SequenceStripPainter(this.sequence);

  final MotionSequence sequence;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || sequence.phases.isEmpty) return;
    final total = math.max(sequence.totalDurationMs, 1);
    const inset = 8.0;
    const gap = 4.0;
    final usable = size.width - inset * 2 - gap * (sequence.phases.length - 1);
    var x = inset;

    for (final phase in sequence.phases) {
      final width = usable * phase.durationMs / total;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, 10, math.max(width, 2), size.height - 20),
        const Radius.circular(10),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: phase.hold
                ? [SpinColors.spark, SpinColors.surfaceHigh]
                : phase.reverse
                ? [SpinColors.emerald, SpinColors.surfaceHigh]
                : [SpinColors.lime, SpinColors.mint],
          ).createShader(rect.outerRect),
      );
      final mid = Offset(x + width / 2, size.height / 2);
      if (phase.hold) {
        // A pause glyph reads as a freeze without needing a label.
        final bar = Paint()
          ..color = SpinColors.ink.withValues(alpha: 0.78)
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          mid.translate(-3, -5),
          mid.translate(-3, 5),
          bar,
        );
        canvas.drawLine(
          mid.translate(3, -5),
          mid.translate(3, 5),
          bar,
        );
      } else {
        final direction = phase.reverse ? -1.0 : 1.0;
        final arrow = Path()
          ..moveTo(mid.dx + direction * 7, mid.dy)
          ..lineTo(mid.dx - direction * 4, mid.dy - 5)
          ..lineTo(mid.dx - direction * 4, mid.dy + 5)
          ..close();
        canvas.drawPath(
          arrow,
          Paint()..color = SpinColors.ink.withValues(alpha: 0.78),
        );
      }
      x += width + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _SequenceStripPainter oldDelegate) =>
      oldDelegate.sequence != sequence;
}
