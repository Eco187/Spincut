import 'package:flutter/material.dart';

import '../../edit_plan/effects.dart';
import 'motion_preview.dart';
import '../theme/spin_theme.dart';

/// Effect chips grouped by category.
///
/// A pick is a whole pass sequence — direction and rate per pass — so motion
/// and speed live in one option rather than two stacked categories. Categories
/// are data-driven from the catalogue, which keeps room for server-supplied
/// groups later.
class EffectPicker extends StatelessWidget {
  const EffectPicker({
    super.key,
    required this.selection,
    required this.onChanged,
    this.catalogue = kDefaultEffectCatalog,
  });

  final EffectSelection selection;
  final ValueChanged<EffectSelection> onChanged;
  final List<EffectOption> catalogue;

  @override
  Widget build(BuildContext context) {
    // Preserve catalogue order for the categories so the UI stays stable even
    // if a remote feed arrives sorted differently.
    final categories = <EffectCategory>[];
    for (final option in catalogue) {
      if (!categories.contains(option.category)) {
        categories.add(option.category);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final category in categories)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (category == EffectCategory.motion) ...[
                  MotionPreview(
                    option:
                        selection[category] ??
                        catalogue.firstWhere((o) => o.category == category),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  _categoryLabel(category),
                  style: const TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w800,
                    color: Colors.white38,
                  ),
                ),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final option in catalogue.where(
                        (o) => o.category == category,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(_chipLabel(option)),
                            selected: selection[category]?.id == option.id,
                            onSelected: (_) => _toggle(category, option),
                            backgroundColor: SpinColors.surfaceAlt,
                            selectedColor: SpinColors.lime,
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                              color: selection[category]?.id == option.id
                                  ? SpinColors.ink
                                  : Colors.white,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                              side: const BorderSide(color: Colors.white12),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// The name plus its pass shorthand, so `HERO FS FX FS` reads as a ramp
  /// instead of a mystery word. Single-pass spins already say it in the name.
  static String _chipLabel(EffectOption option) {
    final text = option.label.toUpperCase();
    return option.passCount == 1 ? text : '$text ${option.pattern}';
  }

  void _toggle(EffectCategory category, EffectOption option) {
    final picks = Map<EffectCategory, EffectOption>.from(selection.byCategory);
    // Re-tapping the active pick clears it. Motion always needs exactly one
    // choice, since there is nothing to render without a spin.
    if (picks[category]?.id == option.id) {
      if (category != EffectCategory.motion) picks.remove(category);
    } else {
      picks[category] = option;
    }
    onChanged(EffectSelection(picks));
  }

  static String _categoryLabel(EffectCategory category) => switch (category) {
    // Not "SPIN" — the screen is already titled SPIN, and a group that reads
    // the same as the page header just looks like a duplicate.
    EffectCategory.motion => 'MOTION',
  };
}
