/// Frame-accurate mapping from a trimmed selection to the frames each pass owns.
///
/// These rules live here rather than inside either consumer because the plan's
/// duration estimate and the renderer must agree exactly: when they diverged,
/// progress ran ahead of the file being written and the music was cut short.
/// Both now call the same functions.
library;

import 'effects.dart';

/// The source frames a trimmed selection names.
///
/// FFmpeg's `end_frame` is exclusive, exactly like `trimEndMs`, so both indices
/// pass straight through after rounding outward — a partial frame at either end
/// is included rather than dropped. Clamping keeps a stale plan from naming a
/// frame the source does not contain.
({int start, int end}) selectionFrames(
  int trimStartMs,
  int trimEndMs,
  double fps,
  int frames,
) {
  if (fps <= 0) return (start: 0, end: 0);
  final start = (trimStartMs / 1000.0 * fps).floor().clamp(0, frames).toInt();
  final end = (trimEndMs / 1000.0 * fps).ceil().clamp(start, frames).toInt();
  return (start: start, end: end);
}

/// The slice of a selection one pass covers, in whole frames.
///
/// A pass owns [sliceStart]..[sliceEnd] of the selection, so consecutive passes
/// meet on the same index: pass *i* ends where pass *i+1* begins. Nothing is
/// duplicated and nothing is skipped, which is what a speed ramp has to do — a
/// boundary that rounded differently per side would show as a stutter exactly
/// where the rate changes.
({int start, int end}) passFrames(
  EffectPass pass,
  int selectionStart,
  int selectionEnd,
  double fps,
) {
  final span = selectionEnd - selectionStart;
  if (span <= 0) return (start: selectionStart, end: selectionStart);
  final first = selectionStart + (span * pass.sliceStart).round();
  var last = selectionStart + (span * pass.sliceEnd).round();
  // The final slice lands exactly on the end; rounding a fraction can otherwise
  // overshoot and make the last leg re-play a frame its neighbour already showed.
  if (pass.sliceEnd >= 1.0) last = selectionEnd;
  if (last <= first) last = first + 1 > selectionEnd ? selectionEnd : first + 1;
  return (
    start: first.clamp(selectionStart, selectionEnd).toInt(),
    end: last.clamp(first, selectionEnd).toInt(),
  );
}

/// The frames an `fps=N/speed` stage emits for [sourceFrames] of input, plus
/// that stage's own output rate.
///
/// Returned together because they cannot be reasoned about apart: the filter
/// resamples to its output rate across the *whole* leg, so a partial second at
/// the end still yields frames — 29 source frames at 50 fps is 48, not zero.
/// Dividing by the source rate instead would report whole seconds only and make
/// a sub-second trim look empty. Callers need the rate anyway to turn these
/// frames back into milliseconds, and taking both from one function is what
/// keeps the plan's duration estimate from drifting off the renderer's parts.
({int frames, int outFps}) resampledFrameCount(
  int sourceFrames,
  double fps,
  double speedFactor,
) {
  final out = outFps(fps, speedFactor);
  if (sourceFrames <= 0 || fps <= 0 || speedFactor <= 0) {
    return (frames: 0, outFps: out);
  }
  return (frames: (sourceFrames * out / fps).round(), outFps: out);
}

/// The output frame rate for a pass, as the integer the `fps` filter is given.
int outFps(double fps, double speedFactor) {
  final rounded = (fps / speedFactor).round();
  return rounded <= 0 ? _defaultFps : rounded;
}

const int _defaultFps = 30;
