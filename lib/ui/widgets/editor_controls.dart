import 'dart:io';

import 'package:flutter/material.dart';

import '../../edit_plan/effects.dart';
import '../../edit_plan/motion_sequence.dart';
import '../theme/spin_theme.dart';
import 'effect_picker.dart';

/// The per-guest controls: which spin to apply, how much of the take to keep,
/// and the primary action.
///
/// Music, frame and shape are deliberately absent — those are decided once at
/// event setup, so asking again between performers is what this screen used to
/// get wrong.
class EditorControls extends StatelessWidget {
  const EditorControls({
    super.key,
    required this.selection,
    required this.onSelection,
    required this.canRender,
    required this.busy,
    required this.onRender,
    required this.output,
    required this.showingResult,
    required this.onShare,
    required this.eventLabel,
    this.sequence,
    this.onEditSequence,
    this.catalogue = kDefaultEffectCatalog,
  });

  /// The active multi-select effect picks, one per category.
  final EffectSelection selection;
  final ValueChanged<EffectSelection> onSelection;
  final bool canRender;
  final bool busy;
  final VoidCallback onRender;
  final File? output;

  /// Whether the spin result is what the viewer is showing. Backing out to
  /// re-trim keeps [output] for saving but has to restore the render action.
  final bool showingResult;
  final VoidCallback onShare;

  /// What the clip inherits from the event, shown read-only so it is clear the
  /// song and border came from the plan rather than being forgotten.
  final String eventLabel;
  final List<EffectOption> catalogue;

  /// The authored motion routine, when one is active. It overrides the quick-pick
  /// catalogue, so the card is shown instead of a selected chip.
  final MotionSequence? sequence;
  final VoidCallback? onEditSequence;

  @override
  Widget build(BuildContext context) {
    // The primary action is pinned below the scroll area instead of living at
    // the bottom of a reverse-scrolled list. Before, the options started at the
    // bottom and the operator had to scroll *up* to discover them; now the
    // action is always reachable and the choices read top-down like a form.
    final action = showingResult && output != null
        ? FilledButton.icon(
            onPressed: onShare,
            icon: const Icon(Icons.ios_share),
            label: const Text('SAVE & SHARE'),
            style: _buttonStyle(SpinColors.lime, SpinColors.ink),
          )
        : FilledButton.icon(
            onPressed: canRender && !busy ? onRender : null,
            icon: const Icon(Icons.auto_awesome),
            label: Text(busy ? 'RENDERING…' : 'RENDER SPIN'),
            style: _buttonStyle(SpinColors.lime, SpinColors.ink),
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                children: [
                  if (onEditSequence != null) ...[
                    _MotionSequenceCard(
                      sequence: sequence,
                      onEdit: onEditSequence!,
                    ),
                    const SizedBox(height: 10),
                  ],
                  EffectPicker(
                    selection: selection,
                    onChanged: onSelection,
                    catalogue: catalogue,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sequence != null
                        ? sequence!.summary
                        : _summaryFor(selection),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12,
                      color: SpinColors.textDim,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      eventLabel,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        color: SpinColors.textFaint,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(width: double.infinity, child: action),
          ),
        ],
      ),
    );
  }

  /// The active spin and its pass pattern, e.g. "Hero (F·S F·X F·S)".
  static String _summaryFor(EffectSelection selection) {
    final option = selection[EffectCategory.motion];
    if (option == null) return 'No effects yet.';
    return '${option.label} (${option.pattern})';
  }

  static ButtonStyle _buttonStyle(Color background, Color foreground) =>
      FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: background,
        foregroundColor: foreground,
        textStyle: const TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: 1,
        ),
      );
}

/// The entry point to Dynamic Motion Sequences, and the at-a-glance summary of
/// the routine currently in force.
///
/// It sits above the quick-pick chips deliberately: the authored routine is the
/// feature, the catalogue is the shortcut. When a sequence is active the chips
/// still work — picking one replaces the sequence — so the card says so rather
/// than hiding the choice.
class _MotionSequenceCard extends StatelessWidget {
  const _MotionSequenceCard({required this.sequence, required this.onEdit});

  final MotionSequence? sequence;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final active = sequence;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        gradient: SpinColors.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: active == null ? SpinColors.outline : SpinColors.lime,
          width: active == null ? 1 : 1.4,
        ),
        boxShadow: active == null
            ? null
            : [
                BoxShadow(
                  color: SpinColors.lime.withValues(alpha: 0.16),
                  blurRadius: 22,
                  spreadRadius: 1,
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.graphic_eq_rounded,
                size: 18,
                color: SpinColors.lime,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'DYNAMIC MOTION',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.3,
                  ),
                ),
              ),
              TextButton(
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  foregroundColor: SpinColors.lime,
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 11,
                    letterSpacing: 1,
                  ),
                ),
                child: Text(active == null ? 'CREATE' : 'EDIT'),
              ),
            ],
          ),
          const SizedBox(height: 2),
          if (active == null)
            const Text(
              'Arrange forward and reverse phases. SpinCut adds the cinematic joins.',
              style: TextStyle(
                fontSize: 11,
                height: 1.35,
                color: SpinColors.textDim,
              ),
            )
          else ...[
            Text(
              active.styleLabel.toUpperCase(),
              style: const TextStyle(
                fontSize: 10,
                letterSpacing: 1.1,
                fontWeight: FontWeight.w800,
                color: SpinColors.mint,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final phase in active.phases) _PhaseChip(phase: phase),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PhaseChip extends StatelessWidget {
  const _PhaseChip({required this.phase});

  final MotionPhase phase;

  @override
  Widget build(BuildContext context) {
    final seconds = phase.durationMs / 1000.0;
    final label = phase.hold
        ? 'H ${seconds.toStringAsFixed(1)}s'
        : '${phase.reverse ? 'R' : 'F'} ${seconds.toStringAsFixed(1)}s';
    final tint = phase.hold
        ? SpinColors.spark
        : (phase.reverse ? SpinColors.emerald : SpinColors.lime);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: phase.hold ? 0.18 : 0.16),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: tint.withValues(alpha: 0.6)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
          color: SpinColors.text,
        ),
      ),
    );
  }
}
