import 'dart:io';

import 'package:flutter/material.dart';

import '../../edit_plan/effects.dart';
import 'effect_picker.dart';

/// The effect multi-select, the in/out summary and the primary action.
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
  });

  /// The live multi-select effect picks, one per category.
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

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        children: [
          EffectPicker(selection: selection, onChanged: onSelection),
          const SizedBox(height: 4),
          Text(
            _summaryFor(selection),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
          const SizedBox(height: 12),
          if (showingResult && output != null)
            FilledButton.icon(
              onPressed: onShare,
              icon: const Icon(Icons.ios_share),
              label: const Text('SAVE & SHARE'),
              style: _buttonStyle(const Color(0xFFB8F36B), const Color(0xFF101114)),
            )
          else
            FilledButton.icon(
              onPressed: canRender && !busy ? onRender : null,
              icon: const Icon(Icons.auto_awesome),
              label: Text(busy ? 'RENDERING…' : 'RENDER SPIN'),
              style: _buttonStyle(const Color(0xFFB8F36B), const Color(0xFF101114)),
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
        textStyle: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1),
      );
}
