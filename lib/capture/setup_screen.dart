import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../ui/widgets/effect_picker.dart';
import 'aspect_preset.dart';
import 'capture_service.dart';
import 'capture_setup.dart';

/// The clip length targets offered before recording. The recorder stops on its
/// own at whichever comes first — this pick or the product limit — so a clip
/// never needs hand-stopping.
const List<int> kLengthChoiceSeconds = [6, 12, 15];

/// Collects every pre-record decision and returns it, or null if backed out.
///
/// Kept separate from the viewfinder so the camera only opens once the settings
/// that need a sensor restart (quality, lens) are already final.
Future<CaptureSetup?> openSetup(BuildContext context, CaptureSetup current) =>
    showModalBottomSheet<CaptureSetup>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101114),
      builder: (_) => _SetupSheet(initial: current),
    );

class _SetupSheet extends StatefulWidget {
  const _SetupSheet({required this.initial});

  final CaptureSetup initial;

  @override
  State<_SetupSheet> createState() => _SetupSheetState();
}

class _SetupSheetState extends State<_SetupSheet> {
  late CaptureSetup _draft = widget.initial;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'SET UP YOUR SPIN',
              style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.6),
            ),
            const SizedBox(height: 4),
            const Text(
              'Everything here is decided before the camera opens.',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            ),
            const SizedBox(height: 18),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Group(
                      title: 'CAMERA',
                      subtitle: 'Changing quality or lens restarts the preview.',
                      children: [
                        _ChipRow<ResolutionPreset>(
                          items: CaptureService.qualityPresets,
                          labelFor: _qualityLabel,
                          selected: _draft.quality,
                          onSelect: (value) =>
                              setState(() => _draft = _draft.copyWith(quality: value)),
                        ),
                        const SizedBox(height: 8),
                        _ChipRow<bool>(
                          items: const [true, false],
                          labelFor: (front) => front ? 'FRONT' : 'BACK',
                          selected: _draft.preferFrontCamera,
                          onSelect: (value) => setState(
                            () => _draft = _draft.copyWith(preferFrontCamera: value),
                          ),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'SHAPE',
                      children: [
                        _ChipRow<AspectPreset>(
                          items: AspectPreset.all,
                          labelFor: (preset) => preset.label,
                          selected: _draft.aspect,
                          onSelect: (value) =>
                              setState(() => _draft = _draft.copyWith(aspect: value)),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'LENGTH',
                      children: [
                        _ChipRow<Object?>(
                          items: [null, ...kLengthChoiceSeconds],
                          labelFor: (seconds) =>
                              seconds == null ? 'MANUAL' : '${seconds}s',
                          selected: _draft.targetSeconds,
                          onSelect: (value) => setState(
                            () => _draft = _draft.copyWith(targetSeconds: value),
                          ),
                        ),
                      ],
                    ),
                    _Group(
                      title: 'EFFECTS',
                      subtitle: 'Each spin is a sequence of passes over your clip.',
                      children: [
                        EffectPicker(
                          selection: _draft.effects,
                          onChanged: (next) =>
                              setState(() => _draft = _draft.copyWith(effects: next)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(_draft),
              icon: const Icon(Icons.fiber_manual_record),
              label: const Text('OPEN CAMERA'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                backgroundColor: const Color(0xFFB8F36B),
                foregroundColor: const Color(0xFF101114),
                textStyle: const TextStyle(
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1,
                ),
              ),
            ),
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

class _Group extends StatelessWidget {
  const _Group({
    required this.title,
    required this.children,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 10,
            letterSpacing: 1.2,
            fontWeight: FontWeight.w800,
            color: Colors.white38,
          ),
        ),
        const SizedBox(height: 6),
        ...children,
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: const TextStyle(fontSize: 11, color: Colors.white30),
          ),
        ],
      ],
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
          backgroundColor: const Color(0xFF1B1D22),
          selectedColor: const Color(0xFFB8F36B),
          labelStyle: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: item == selected
                ? const Color(0xFF101114)
                : Colors.white,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Colors.white12),
          ),
        ),
    ],
  );
}
