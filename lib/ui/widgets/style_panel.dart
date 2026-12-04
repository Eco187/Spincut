import 'dart:io';

import 'package:flutter/material.dart';

import '../../edit_plan/style.dart';
import '../theme/spin_theme.dart';

/// One compact row for the editor's optional layers: a leading icon, a label
/// that explains what is picked (or offers to pick it), and trailing controls.
class StyleRow extends StatelessWidget {
  const StyleRow({super.key, required this.icon, required this.child});

  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Row(
      children: [
        Icon(icon, size: 18, color: SpinColors.lime),
        const SizedBox(width: 8),
        Expanded(child: child),
      ],
    ),
  );
}

/// Frame style chips: None plus the colour presets, each drawn as its swatch.
class FramePicker extends StatelessWidget {
  const FramePicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final preset in FrameStyle.presets)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(preset.label),
              selected: selected == preset.id,
              onSelected: (_) => onChanged(preset.id),
              avatar: preset.isNone
                  ? const Icon(Icons.block_rounded, size: 16)
                  : Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: preset.color,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white24),
                      ),
                    ),
              selectedColor: SpinColors.lime,
              labelStyle: TextStyle(
                fontSize: 12,
                color: selected == preset.id ? SpinColors.ink : Colors.white,
              ),
              backgroundColor: SpinColors.surfaceAlt,
              showCheckmark: false,
            ),
          ),
      ],
    ),
  );
}

/// Everything the music row needs to draw itself, bundled so the editor's
/// private state does not leak into widget parameters one by one.
class MusicPanelState {
  const MusicPanelState({
    required this.fileName,
    required this.durationMs,
    required this.startMs,
    required this.endMs,
    required this.volume,
    required this.loop,
    required this.busy,
    required this.onPick,
    required this.onTrim,
    required this.onVolume,
    required this.onLoop,
    required this.onClear,
    required this.onSearch,
    required this.onAudition,
    required this.onFade,
    required this.onSaveTrim,
    required this.onNewTrim,
    required this.onApplyTrim,
    required this.onDeleteTrim,
    this.auditioning = false,
    this.auditionPositionMs = 0,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    this.trimPresets = const [],
    this.activeTrimPresetId = '',
  });

  /// Null until a song has been imported.
  final String? fileName;

  /// Duration of the imported song; zero until it has been probed.
  final int durationMs;
  final int startMs;
  final int endMs;
  final double volume;
  final bool loop;

  /// True while the import or probe is still running.
  final bool busy;

  final VoidCallback onPick;
  final void Function(int startMs, int endMs) onTrim;
  final ValueChanged<double> onVolume;
  final ValueChanged<bool> onLoop;
  final VoidCallback onClear;
  final VoidCallback onSearch;
  final VoidCallback onAudition;
  final void Function(int fadeInMs, int fadeOutMs) onFade;
  final VoidCallback onSaveTrim;
  final VoidCallback onNewTrim;
  final ValueChanged<String> onApplyTrim;
  final ValueChanged<String> onDeleteTrim;
  final bool auditioning;
  final int auditionPositionMs;
  final int fadeInMs;
  final int fadeOutMs;
  final List<MusicTrimPreset> trimPresets;
  final String activeTrimPresetId;
}

/// The music row: import button, file name with start/end trim sliders shown
/// once a track is loaded, volume, loop toggle, and a way to clear it.
class MusicPanel extends StatelessWidget {
  const MusicPanel({super.key, required this.state});

  final MusicPanelState state;

  static String _clock(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final name = state.fileName;
    if (name == null) {
      // Search leads: one tap opens the mainstream search, pick a song, hear
      // the preview and save it as an MP3. FILES stays for a song already on
      // the phone.
      return StyleRow(
        icon: Icons.music_note_rounded,
        child: Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: state.busy ? null : state.onSearch,
                icon: const Icon(Icons.search_rounded, size: 18),
                label: Text(state.busy ? 'LOADING…' : 'SEARCH MUSIC'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(40),
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: state.busy ? null : state.onPick,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('FILES'),
            ),
          ],
        ),
      );
    }

    final total = state.durationMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StyleRow(
          icon: Icons.music_note_rounded,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: state.busy ? null : state.onSearch,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
                child: const Text('CHANGE'),
              ),
              IconButton(
                tooltip: 'Audition selected trim',
                onPressed: state.onAudition,
                icon: Icon(
                  state.auditioning
                      ? Icons.stop_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
              IconButton(
                tooltip: state.loop
                    ? 'Looping — tap to stop'
                    : 'Not looping — tap to loop',
                onPressed: () => state.onLoop(!state.loop),
                icon: Icon(
                  Icons.repeat_rounded,
                  size: 18,
                  color: state.loop ? SpinColors.lime : Colors.white38,
                ),
              ),
              IconButton(
                tooltip: 'Remove music',
                onPressed: state.onClear,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
        if (total > 0) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _LabeledSlider(
                  label: 'start ${_clock(state.startMs)}',
                  value: state.startMs / total,
                  onChanged: (fraction) =>
                      state.onTrim((fraction * total).round(), state.endMs),
                ),
                _LabeledSlider(
                  label: 'end ${_clock(state.endMs)}',
                  value: state.endMs / total,
                  onChanged: (fraction) =>
                      state.onTrim(state.startMs, (fraction * total).round()),
                ),
                _LabeledSlider(
                  label: 'volume ${(state.volume * 100).round()}%',
                  value: state.volume,
                  onChanged: state.onVolume,
                ),
                _LabeledSlider(
                  label: 'fade in ${(state.fadeInMs / 1000).round()}s',
                  value: (state.fadeInMs / 2000).clamp(0.0, 1.0),
                  onChanged: (value) =>
                      state.onFade((value * 2000).round(), state.fadeOutMs),
                ),
                _LabeledSlider(
                  label: 'fade out ${(state.fadeOutMs / 1000).round()}s',
                  value: (state.fadeOutMs / 2000).clamp(0.0, 1.0),
                  onChanged: (value) =>
                      state.onFade(state.fadeInMs, (value * 2000).round()),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final preset in state.trimPresets)
                      InputChip(
                        label: Text(preset.label),
                        selected: preset.id == state.activeTrimPresetId,
                        onPressed: () => state.onApplyTrim(preset.id),
                        onDeleted: () => state.onDeleteTrim(preset.id),
                      ),
                    TextButton.icon(
                      onPressed: state.onSaveTrim,
                      icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                      label: Text(
                        state.activeTrimPresetId.isEmpty
                            ? 'SAVE TRIM'
                            : 'UPDATE TRIM',
                      ),
                    ),
                    if (state.activeTrimPresetId.isNotEmpty)
                      TextButton(
                        onPressed: state.onNewTrim,
                        child: const Text('NEW TRIM'),
                      ),
                  ],
                ),
                if (state.auditioning)
                  LinearProgressIndicator(
                    value: total <= 0
                        ? null
                        : ((state.auditionPositionMs - state.startMs) /
                                  (state.endMs - state.startMs))
                              .clamp(0.0, 1.0),
                  ),
              ],
            ),
          ),
        ] else
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Reading the song…',
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ),
      ],
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;

  /// 0..1.
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 92,
        child: Text(
          label,
          style: const TextStyle(fontSize: 11, color: Colors.white54),
        ),
      ),
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2,
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          ),
          child: Slider(
            value: value.clamp(0.0, 1.0),
            activeColor: SpinColors.lime,
            inactiveColor: Colors.white12,
            onChanged: onChanged,
          ),
        ),
      ),
    ],
  );
}

/// Lays [overlay] over whatever [footage] draws, where the encoder will put it.
///
/// Both callers — the editor's result viewer and the setup sheet's placement
/// preview — size themselves differently from the output frame, so the renderer's
/// pixel maths is replayed as fractions of the free space rather than as its
/// integer output coordinates. Rounding first and scaling after would bias the
/// mark toward the anchored edge by a whole step of that rounding at preview
/// size; taking the fraction straight keeps the corner the same one the render
/// lands in, which is all an aiming aid has to guarantee.
class OverlayLayer extends StatelessWidget {
  const OverlayLayer({
    super.key,
    required this.overlay,
    required this.footage,
    this.placeholder = const SizedBox.shrink(),
    this.positionOverride,
    this.showSafeArea = false,
  });

  final OverlayStyle overlay;
  final Widget footage;
  final Offset? positionOverride;
  final bool showSafeArea;

  /// Shown when no image has been picked yet, so a preview can still be laid
  /// out while the picker is empty.
  final Widget placeholder;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      // Sized, not expanded: inside a scrollable sheet the cross axis is
      // loose and `StackFit.expand` would hand the footage an infinite box.
      // The footage carries its own dimensions, so the stack takes them and
      // everything else lands on top of that.
      footage,
      if (overlay.isNone)
        Positioned.fill(child: placeholder)
      else
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final outW = constraints.maxWidth;
              final outH = constraints.maxHeight;
              if (outW <= 0 || outH <= 0) return const SizedBox.shrink();
              final geometry = overlay.geometry(outW.round(), outH.round());
              final boxW = outW - geometry.imgW.toDouble();
              final boxH = outH - geometry.imgH.toDouble();
              if (boxW < 0 || boxH < 0) return const SizedBox.shrink();
              final anchor = overlay.anchor;
              final x =
                  positionOverride?.dx ??
                  switch (anchor) {
                    OverlayAnchor.topLeft ||
                    OverlayAnchor.centerLeft ||
                    OverlayAnchor.bottomLeft => boxW * overlay.xOffset,
                    OverlayAnchor.topCenter ||
                    OverlayAnchor.center ||
                    OverlayAnchor.bottomCenter => boxW / 2,
                    OverlayAnchor.topRight ||
                    OverlayAnchor.centerRight ||
                    OverlayAnchor.bottomRight => boxW * (1 - overlay.xOffset),
                  };
              final y =
                  positionOverride?.dy ??
                  switch (anchor) {
                    OverlayAnchor.topLeft ||
                    OverlayAnchor.topCenter ||
                    OverlayAnchor.topRight => boxH * overlay.yOffset,
                    OverlayAnchor.centerLeft ||
                    OverlayAnchor.center ||
                    OverlayAnchor.centerRight => boxH / 2,
                    OverlayAnchor.bottomLeft ||
                    OverlayAnchor.bottomCenter ||
                    OverlayAnchor.bottomRight => boxH * (1 - overlay.yOffset),
                  };
              return Stack(
                children: [
                  if (showSafeArea)
                    Positioned.fill(
                      left: outW * 0.05,
                      top: outH * 0.05,
                      right: outW * 0.05,
                      bottom: outH * 0.05,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white38),
                        ),
                      ),
                    ),
                  Positioned(
                    left: x,
                    top: y,
                    child: Opacity(
                      opacity: overlay.opacity.clamp(0.0, 1.0),
                      child: Image.file(
                        File(overlay.sourcePath),
                        width: geometry.imgW.toDouble(),
                        fit: BoxFit.contain,
                        // A logo that cannot be read must not blank the
                        // preview.
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
    ],
  );
}

/// Everything the overlay row needs, bundled the way [MusicPanelState] does so
/// the sheet's private state does not leak into parameters one by one.
class OverlayPanelState {
  const OverlayPanelState({
    required this.fileName,
    required this.style,
    required this.busy,
    required this.aspectKnown,
    required this.onPick,
    required this.onAnchor,
    required this.onOffset,
    required this.onScale,
    required this.onOpacity,
    required this.onClear,
  });

  /// Null until a picture has been imported.
  final String? fileName;
  final OverlayStyle style;

  /// True while the import or its measurement is still running.
  final bool busy;

  /// False until the file's real shape has been read. The sliders work either
  /// way; this only decides whether the caption warns about the height.
  final bool aspectKnown;

  final VoidCallback onPick;
  final void Function(OverlayAnchor) onAnchor;

  /// Fractional inset within the space the image does not occupy, 0..1.
  final void Function(double x, double y) onOffset;
  final ValueChanged<double> onScale;
  final ValueChanged<double> onOpacity;
  final VoidCallback onClear;
}

/// The logo row: import, a nine-way anchor grid, and the sliders that finish
/// the placement. Kept deliberately plain — the booth operator sets this once
/// between guests, standing.
class OverlayPanel extends StatelessWidget {
  const OverlayPanel({super.key, required this.state});

  final OverlayPanelState state;

  static const double _minScale = 0.06;
  static const double _maxScale = 0.6;

  @override
  Widget build(BuildContext context) {
    final name = state.fileName;
    if (name == null) {
      return StyleRow(
        icon: Icons.vignette_rounded,
        child: TextButton.icon(
          onPressed: state.busy ? null : state.onPick,
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
          label: Text(state.busy ? 'LOADING…' : 'ADD BANNER'),
        ),
      );
    }

    final scaleFraction =
        (state.style.widthScale - _minScale) / (_maxScale - _minScale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StyleRow(
          icon: Icons.vignette_rounded,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              IconButton(
                tooltip: 'Remove banner',
                onPressed: state.onClear,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final anchor in OverlayAnchor.values)
                ChoiceChip(
                  label: Text(anchor.label),
                  selected: anchor == state.style.anchor,
                  onSelected: (_) => state.onAnchor(anchor),
                  backgroundColor: SpinColors.surfaceAlt,
                  selectedColor: SpinColors.lime,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: anchor == state.style.anchor
                        ? SpinColors.ink
                        : Colors.white,
                  ),
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Colors.white12),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Column(
            children: [
              _LabeledSlider(
                label: 'across ${(state.style.xOffset * 100).round()}%',
                value: state.style.xOffset,
                onChanged: (fraction) =>
                    state.onOffset(fraction, state.style.yOffset),
              ),
              _LabeledSlider(
                label: 'down ${(state.style.yOffset * 100).round()}%',
                value: state.style.yOffset,
                onChanged: (fraction) =>
                    state.onOffset(state.style.xOffset, fraction),
              ),
              _LabeledSlider(
                label: 'size ${(state.style.widthScale * 100).round()}%',
                value: scaleFraction,
                onChanged: (fraction) => state.onScale(
                  _minScale + fraction * (_maxScale - _minScale),
                ),
              ),
              _LabeledSlider(
                label: 'opacity ${(state.style.opacity * 100).round()}%',
                value: state.style.opacity,
                onChanged: state.onOpacity,
              ),
            ],
          ),
        ),
        if (!state.aspectKnown)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Text(
              'Logo height not measured yet — it is being treated as square.',
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ),
      ],
    );
  }
}
