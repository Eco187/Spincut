import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/render/ffmpeg_render_backend.dart';

void main() {
  const source = '/tmp/clip.mp4';
  const out = '/tmp/out.mp4';

  EditPlan plan({
    int startMs = 0,
    int endMs = 2000,
    EffectOption effect = kBoomerang,
  }) => EditPlan(
    sourcePath: source,
    trimStartMs: startMs,
    trimEndMs: endMs,
    effects: EffectSelection.of([effect]),
  );

  List<RenderPart> partsOf(
    EditPlan editPlan, {
    int frames = 300,
    double fps = 30,
    String codec = 'libx264',
  }) => FfmpegRenderBackend.buildRenderParts(
    editPlan,
    frames: frames,
    fps: fps,
    outputPath: out,
    codec: codec,
  );

  /// FFmpeg rejects a chain whose first filter has no input label with
  /// "Cannot find a matching stream for unlabeled input pad 0" — which string
  /// assertions alone never caught on-device. Every chain must open `[label]`.
  void expectGraphWellFormed(String graph) {
    for (final chain in graph.split(';').where((c) => c.trim().isNotEmpty)) {
      expect(
        RegExp(r'^\[[^\]]+\]').hasMatch(chain),
        isTrue,
        reason: 'chain does not start with an input label: $chain',
      );
    }
  }

  final windowTrim = RegExp(r'trim=start_frame=(\d+):end_frame=(\d+),setpts');

  /// Frames handed to one part's `reverse` stage: the window trim that sits
  /// right before `setpts`, not the outer trim that selects the leg.
  RegExpMatch? window(RenderPart part) =>
      windowTrim.allMatches(part.graph).lastOrNull;

  int windowSize(RenderPart part) {
    final match = window(part);
    if (match == null) return 0;
    return int.parse(match.group(2)!) - int.parse(match.group(1)!);
  }

  int windowStart(RenderPart part) => int.parse(window(part)!.group(1)!);

  group('buildRenderParts', () {
    test('converts millisecond trim to frame indices at the source rate', () {
      final graph = partsOf(plan(startMs: 500, endMs: 1500)).first.graph;

      expect(graph, contains('trim=start_frame=15:end_frame=45'));
    });

    // A forward-only spin needs no staging files: one graph, one process.
    test('a forward-only plan renders as a single graph', () {
      final parts = partsOf(plan(effect: kForward));

      expect(parts, hasLength(1));
      expect(parts.single.partName, isEmpty);
      expect(parts.single.arguments.last, out);
      expect(parts.single.graph, contains('[outv]'));
      expect(parts.single.graph, isNot(contains('segment')));
    });

    // Speed still rides in each leg's fps stage instead of a setpts stretch, so
    // every pass stays on whole-frame boundaries.
    test('a multi-pass forward plan splits one base and concatenates', () {
      final graph = partsOf(plan(effect: kHero)).single.graph;

      expect(graph, contains('[base];[base]split=3[p0][p1][p2];'));
      // Hero is a slow-fast-slow ramp: each pass owns its own third of the
      // selection, so the footage plays once at three rates rather than three
      // times whole. 60 frames -> 0..18, 18..42, 42..60.
      // 0.6x -> 50fps, 1.5x -> 20fps, 0.6x -> 50fps.
      expect(
        graph,
        contains(
          '[p0]trim=start_frame=0:end_frame=18,setpts=PTS-STARTPTS,'
          'fps=50[f0];',
        ),
      );
      expect(
        graph,
        contains(
          '[p1]trim=start_frame=18:end_frame=42,setpts=PTS-STARTPTS,'
          'fps=20[f1];',
        ),
      );
      expect(
        graph,
        contains(
          '[p2]trim=start_frame=42:end_frame=60,setpts=PTS-STARTPTS,'
          'fps=50[f2];',
        ),
      );
      expect(graph, contains('[f0][f1][f2]concat=n=3:v=1:a=0[outv]'));
      expect(graph, isNot(contains('setpts=PTS/')));
      expectGraphWellFormed(graph);
    });

    // The ramp bug this replaces: every pass replayed the entire trimmed range,
    // so a hero spin was three full copies of the clip at different speeds.
    test('ramp passes tile the selection exactly once', () {
      for (final option in [kHero, kSlowFast]) {
        final plan = EditPlan(
          sourcePath: source,
          trimStartMs: 0,
          trimEndMs: 5000,
          effects: EffectSelection.of([option]),
        );
        // 5 s at 30 fps = 150 frames: the first fork starts there and the last
        // ends there, with each boundary shared by its neighbours.
        final graph = partsOf(plan, frames: 150).single.graph;
        final forks = RegExp(r'\[p\d+\]trim=start_frame=(\d+):end_frame=(\d+)')
            .allMatches(graph)
            .toList();
        expect(
          forks,
          hasLength(option.passes.length),
          reason: '${option.id} does not give each pass its own slice',
        );
        expect(forks.first.group(1), '0');
        expect(forks.last.group(2), '150');
        for (var i = 1; i < forks.length; i++) {
          expect(
            forks[i].group(1),
            forks[i - 1].group(2),
            reason:
                '${option.id} leaves a gap between passes '
                '${i - 1} and $i',
          );
        }
      }
    });

    // The memory fix, in one test: `reverse` keeps every frame of its input in
    // RAM, so it only ever sees one bounded window. Forking a leg into a pad per
    // frame instead (`segment` + `select` + `concat`) crashed libavfilter at
    // graph-parse time on the device build, at any window size.
    test('a boomerang renders one part per leg', () {
      final parts = partsOf(plan());

      expect(parts, hasLength(2));
      expect(parts[0].partName, endsWith('f.ts'));
      expect(parts[1].partName, endsWith('r.ts'));
      // Forward leg: one plain chain, no reversal and no second trim.
      expect(
        parts[0].graph,
        '[0:v]trim=start_frame=0:end_frame=60,setpts=PTS-STARTPTS,'
        'scale=1080x1920:force_original_aspect_ratio=increase,'
        'crop=w=1080:h=1920,setsar=1,format=yuv420p,fps=30[outv]',
      );
      // Reversed leg: 60 frames fit inside one window, so still one part — with
      // the window trim bounding what `reverse` holds. It opens at frame 1, not
      // 0: the turnaround frame was already shown at the end of the forward leg.
      expect(
        parts[1].graph,
        '[0:v]trim=start_frame=0:end_frame=60,setpts=PTS-STARTPTS,'
        'scale=1080x1920:force_original_aspect_ratio=increase,'
        'crop=w=1080:h=1920,setsar=1,format=yuv420p,fps=30,'
        'trim=start_frame=1:end_frame=60,setpts=PTS-STARTPTS,reverse[outv]',
      );
      expect(parts.map((p) => p.durationMs), [2000.0, 59 / 30 * 1000]);
      for (final part in parts) {
        expectGraphWellFormed(part.graph);
        expect(part.arguments.last, endsWith('.ts'));
      }
    });

    test('a four-pass spin gets four legs in order', () {
      final parts = partsOf(plan(effect: kTriple));

      // F,R,F,R — every leg is one window at this length.
      expect(parts, hasLength(4));
      expect(parts.map((p) => p.partName.endsWith('r.ts')), [
        false,
        true,
        false,
        true,
      ]);
      // Forward legs need no reversal, only a rate.
      expect(parts[0].graph, endsWith('fps=30[outv]'));
      expect(parts[2].graph, endsWith('fps=30[outv]'));
      expect(parts[0].graph, isNot(contains(',reverse')));
      expect(parts[1].graph, endsWith(',reverse[outv]'));
      expect(parts[3].graph, endsWith(',reverse[outv]'));
      for (final part in parts) {
        expectGraphWellFormed(part.graph);
      }
    });

    test('reverse-only keeps a short leg in one process', () {
      final parts = partsOf(plan(effect: kReverse));

      expect(parts, hasLength(1));
      expect(parts.single.partName, endsWith('r.ts'));
      expect(parts.single.graph, endsWith(',reverse[outv]'));
      // No split or segment — there is nothing to branch one base into.
      expect(parts.single.graph, isNot(contains('split')));
      expect(parts.single.graph, isNot(contains('segment')));
      expectGraphWellFormed(parts.single.graph);
    });

    // Peak usage must depend on the window size, not on how long the clip runs.
    // An unbounded window would bring the OOM kill straight back.
    test('reversal windows stay bounded no matter how long the leg is', () {
      final window = FfmpegRenderBackend.reversalWindow;
      final parts = partsOf(plan(endMs: 15000), frames: 500);
      final reversed = parts
          .where((p) => p.partName.endsWith('r.ts'))
          .toList();

      // 15 s at 30 fps = 450 frames per leg: one forward part plus exactly
      // enough windows to cover the reversed twin.
      expect(parts, hasLength(1 + (449 / window).ceil()));
      expect(reversed, hasLength((449 / window).ceil()));
      expect(reversed.map(windowSize), everyElement(lessThanOrEqualTo(window)));
      // 450 forward frames plus 449 reversed: the apex frame is shared, so a
      // mirrored leg must not replay it or the turnaround hitches.
      expect(reversed.map(windowSize).reduce((a, b) => a + b), 449);
      // Windows walk the leg backwards, newest first — that ordering *is* the
      // reversal once the copy pass splices the parts. The oldest window opens
      // one frame in, which is the dropped apex.
      final starts = reversed.map(windowStart).toList();
      expect(
        starts.first,
        ((449 - 1) ~/ window) * window,
        reason: 'the newest window is encoded first',
      );
      // Strictly descending: the copy pass splices parts front-to-back, so this
      // ordering alone is what turns the leg around.
      for (var i = 1; i < starts.length; i++) {
        expect(starts[i], lessThan(starts[i - 1]));
      }
      expect(
        starts.last,
        1,
        reason: 'the apex frame is not repeated at the join',
      );
      expect(reversed.every((p) => p.graph.endsWith(',reverse[outv]')), isTrue);
    });

    test('every reversed part buffers at most one window of frames', () {
      final window = FfmpegRenderBackend.reversalWindow;
      for (final option in kDefaultEffectCatalog) {
        // A 5-second clip: long enough that a slowed leg exceeds one window.
        for (final part in partsOf(plan(effect: option), frames: 150)) {
          if (!part.partName.endsWith('r.ts')) continue;
          expect(
            part.graph,
            endsWith(',reverse[outv]'),
            reason: '${option.id} lost its reversal',
          );
          expect(
            windowSize(part),
            lessThanOrEqualTo(window),
            reason: '${option.id} buffers a whole leg again',
          );
        }
      }
    });

    test('every part of every catalogue mode is well-formed', () {
      for (final option in kDefaultEffectCatalog) {
        for (final part in partsOf(plan(effect: option))) {
          expectGraphWellFormed(part.graph);
        }
      }
    });

    test('a slow return leg mixes directions and rates', () {
      final window = FfmpegRenderBackend.reversalWindow;
      final parts = partsOf(plan(effect: kBoomerangSlow));

      // Forward leg stays one part; the 0.6x return leg plays as 100 frames, so
      // it splits into windows of at most [window] before `reverse`. One frame
      // fewer reaches the join: the apex already ended the forward leg.
      expect(parts, hasLength(1 + (99 / window).ceil()));
      expect(parts[0].partName, endsWith('f.ts'));
      expect(parts[0].graph, isNot(contains(',reverse')));
      final reversed = parts.skip(1).toList();
      expect(
        reversed,
        everyElement(
          predicate<RenderPart>(
            (p) =>
                p.graph.contains('fps=50') &&
                p.graph.endsWith(',reverse[outv]'),
          ),
        ),
      );
      expect(reversed.map(windowSize).reduce((a, b) => a + b), 99);
      // The estimate is in the finished spin's playback time: 60 frames at 30
      // fps forward, 99 at the return leg's own 50 fps.
      expect(
        plan(effect: kBoomerangSlow).estimatedOutputDurationMs(300, 30),
        (2000 + 99 / 50 * 1000).round(),
      );
    });

    // The reason the music cap and the progress bar were both wrong: any leg
    // whose resample rate differs from the source used to be converted back at
    // 30 fps, so a slow return leg read as far longer than what was written.
    test('the estimate is playback time, not frames at the source rate', () {
      final parts = partsOf(plan(effect: kBoomerangSlow));
      expect(
        plan(effect: kBoomerangSlow).estimatedOutputDurationMs(300, 30),
        parts.fold<double>(0, (sum, p) => sum + p.durationMs).round(),
      );
      // 2 s forward plus ~2 s of 50 fps return footage — where the leg's own
      // rate matters: 99 frames read as 3300 ms at the source rate but 1980 ms
      // at 50 fps, and only the latter is what plays.
      expect(
        plan(effect: kBoomerangSlow).estimatedOutputDurationMs(300, 30),
        (2000 + 99 / 50 * 1000).round(),
      );
    });

    test('playback at 1x keeps the source frame rate', () {
      final graph = partsOf(plan(effect: kForward)).single.graph;

      expect(graph, contains('fps=30'));
      expect(graph, isNot(contains('setpts=PTS/')));
    });

    test('forces exact even output dimensions via scale then crop', () {
      final graph = partsOf(plan()).first.graph;

      expect(
        graph,
        contains('scale=1080x1920:force_original_aspect_ratio=increase'),
      );
      // crop needs named dimensions; the bare WxH form is parsed as an
      // expression for w and aborts the whole render.
      expect(graph, contains('crop=w=1080:h=1920'));
      expect(graph, isNot(contains('crop=1080x1920')));
    });

    test('clamps a trim that runs past the end of the source', () {
      final graph = partsOf(
        plan(startMs: 1000, endMs: 99999),
        frames: 150,
      ).first.graph;

      expect(graph, contains('trim=start_frame=30:end_frame=150'));
    });

    test('rejects a trim that selects no frames', () {
      expect(
        () => partsOf(plan(startMs: 5000, endMs: 6000), frames: 60),
        throwsA(isA<RenderException>()),
      );
    });

    test('a sub-frame trim still selects one frame rather than failing', () {
      final graph = partsOf(plan(startMs: 0, endMs: 1)).first.graph;

      expect(graph, contains('trim=start_frame=0:end_frame=1'));
    });

    test('drops audio and writes h264', () {
      final args = partsOf(plan()).first.arguments;

      expect(args, contains('-an'));
      expect(args, contains('libx264'));
      // A part is concatenated and thrown away, so indexing it would be waste.
      expect(args, isNot(contains('+faststart')));
    });

    test('the finished single-graph spin is written faststart', () {
      final args = partsOf(plan(effect: kForward)).single.arguments;

      expect(args, containsAllInOrder(['-movflags', '+faststart']));
      expect(args.last, out);
    });

    test('hardware codec replaces the cpu encoder and its quality flags', () {
      final args = partsOf(plan(), codec: 'h264_mediacodec').first.arguments;

      expect(args[args.indexOf('-c:v') + 1], 'h264_mediacodec');
      // MediaCodec has no CRF or preset; passing them fails the whole encode.
      expect(args, isNot(contains('crf')));
      expect(args, isNot(contains('veryfast')));
      // It takes an average bitrate instead, scaled to the output size.
      expect(args[args.indexOf('-b:v') + 1], matches(RegExp(r'^\d+k$')));
    });

    test('the frame graph is identical for both encoders', () {
      final hw = partsOf(plan(), codec: 'h264_mediacodec').map((p) => p.graph);
      final sw = partsOf(plan()).map((p) => p.graph);

      expect(hw, sw);
    });

    test('rounds a fractional frame rate for the fps filter', () {
      final graph = partsOf(plan(), fps: 29.970029970029966).first.graph;

      expect(graph, contains('fps=30'));
    });
  });

  group('concatenation', () {
    test('stitches parts by copy so nothing is re-encoded', () {
      final args = FfmpegRenderBackend.concatArgumentsFor('/tmp/list.txt', out);

      expect(args, containsAllInOrder(['-f', 'concat', '-safe', '0']));
      expect(args, containsAllInOrder(['-c', 'copy']));
      expect(args, containsAllInOrder(['-movflags', '+faststart']));
      expect(args, isNot(contains('libx264')));
      // Re-indexing an Annex-B bitstream corrupts it; the parts are already
      // elementary streams.
      expect(args, isNot(contains('h264_mp4toannexb')));
      expect(args.last, out);
    });

    test('pins every part duration in the playlist', () {
      const parts = [
        RenderPart(partName: 'a.ts', durationMs: 2400, arguments: []),
        RenderPart(partName: 'b.ts', durationMs: 117.647, arguments: []),
        RenderPart(partName: 'c.ts', durationMs: 1400, arguments: []),
      ];

      expect(
        FfmpegRenderBackend.concatListFor(parts),
        "file 'a.ts'\n"
        'duration 2.400000\n'
        "file 'b.ts'\n"
        'duration 0.117647\n'
        "file 'c.ts'\n"
        'duration 1.400000',
      );
    });
  });
}
