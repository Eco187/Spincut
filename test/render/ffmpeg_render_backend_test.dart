import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/render/ffmpeg_render_backend.dart';

void main() {
  const source = '/tmp/clip.mp4';
  const out = '/tmp/out.mp4';

  EditPlan plan({int startMs = 0, int endMs = 2000, EffectOption effect = kBoomerang}) =>
      EditPlan(
        sourcePath: source,
        trimStartMs: startMs,
        trimEndMs: endMs,
        effects: EffectSelection.of([effect]),
      );

  String graphOf(List<String> args) => args[args.indexOf('-filter_complex') + 1];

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

  group('buildFfmpegArguments', () {
    test('converts millisecond trim to frame indices at the source rate', () {
      final args = FfmpegRenderBackend.buildFfmpegArguments(
        plan(startMs: 500, endMs: 1500),
        frames: 300,
        fps: 30,
        outputPath: out,
      );

      expect(graphOf(args), contains('trim=start_frame=15:end_frame=45'));
    });

    // The base is split N ways and every leg carries its own rate; concat takes
    // them back in sequence order.
    test('boomerang splits the base and concatenates its reverse', () {
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          plan(),
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      expect(graph, contains('[base];[base]split=2[p0][p1];'));
      expect(graph, contains('[p0]fps=30[p0out]'));
      expect(graph, contains('[p1]fps=30,reverse[p1out]'));
      expect(graph, contains('[p0out][p1out]concat=n=2:v=1:a=0[outv]'));
      expectGraphWellFormed(graph);
    });

    test('a four-pass spin gets four legs in order', () {
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          plan(effect: kTriple),
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      expect(graph, contains('[base];[base]split=4[p0][p1][p2][p3];'));
      expectGraphWellFormed(graph);
      expect(graph, contains('[p1]fps=30,reverse[p1out]'));
      expect(graph, contains('[p3]fps=30,reverse[p3out]'));
      // Forward legs need no reversal, only a rate.
      expect(graph, contains('[p2]fps=30[p2out]'));
      expect(graph, contains('[p0out][p1out][p2out][p3out]concat=n=4:v=1:a=0[outv]'));
    });

    test('reverse-only skips the concat entirely', () {
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          plan(effect: kReverse),
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      expect(graph, contains('[base]reverse[outv]'));
      expect(graph, isNot(contains('concat')));
    });

    // Speed is folded into each leg's fps stage instead of a setpts stretch, so
    // every pass stays on whole-frame boundaries and a reverse leg still matches
    // its forward twin frame for frame.
    test('a single slow pass resamples the frame rate', () {
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          plan(effect: kSlowMotion),
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      expect(graph, contains('fps=50'));
      expect(graph, isNot(contains('setpts=PTS/')));
    });

    test('the hero ramp gives each pass its own rate', () {
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          plan(effect: kHero),
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      // 0.6x -> 50fps, 1.5x -> 20fps, 0.6x -> 50fps.
      expect(graph, contains('[p0]fps=50[p0out]'));
      expect(graph, contains('[p1]fps=20[p1out]'));
      expect(graph, contains('[p2]fps=50[p2out]'));
      expect(graph, isNot(contains('reverse')));
    });

    test('a boomerang with a slow return leg mixes directions and rates', () {
      final stacked = plan(effect: kBoomerangSlow);
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          stacked,
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      expect(graph, contains('[p0]fps=30[p0out]'));
      expect(graph, contains('[p1]fps=50,reverse[p1out]'));
      expect(stacked.passes.length, 2);
      // Forward pass at 1x plus a reversed pass slowed to 0.6x.
      expect(stacked.estimatedOutputDurationMs, (2000 + 2000 / 0.6).round());
    });

    test('playback at 1x keeps the source frame rate', () {
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          plan(effect: kForward),
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      expect(graph, contains('fps=30'));
      expect(graph, isNot(contains('setpts=PTS/')));
    });

    test('every catalogue mode builds a well-formed graph', () {
      for (final option in kDefaultEffectCatalog) {
        expectGraphWellFormed(
          graphOf(FfmpegRenderBackend.buildFfmpegArguments(
            plan(effect: option),
            frames: 300,
            fps: 30,
            outputPath: out,
          )),
        );
      }
    });

    test('forces exact even output dimensions via scale then crop', () {
      final graph = graphOf(
        FfmpegRenderBackend.buildFfmpegArguments(
          plan(),
          frames: 300,
          fps: 30,
          outputPath: out,
        ),
      );

      expect(graph, contains('scale=1080x1920:force_original_aspect_ratio=increase'));
      // crop needs named dimensions; the bare WxH form is parsed as an
      // expression for w and aborts the whole render.
      expect(graph, contains('crop=w=1080:h=1920'));
      expect(graph, isNot(contains('crop=1080x1920')));
    });

    test('clamps a trim that runs past the end of the source', () {
      final args = FfmpegRenderBackend.buildFfmpegArguments(
        plan(startMs: 1000, endMs: 99999),
        frames: 150,
        fps: 30,
        outputPath: out,
      );

      expect(graphOf(args), contains('trim=start_frame=30:end_frame=150'));
    });

    test('rejects a trim that selects no frames', () {
      expect(
        () => FfmpegRenderBackend.buildFfmpegArguments(
          plan(startMs: 5000, endMs: 6000),
          frames: 60,
          fps: 30,
          outputPath: out,
        ),
        throwsA(isA<RenderException>()),
      );
    });

    test('a sub-frame trim still selects one frame rather than failing', () {
      final args = FfmpegRenderBackend.buildFfmpegArguments(
        plan(startMs: 0, endMs: 1),
        frames: 300,
        fps: 30,
        outputPath: out,
      );

      expect(graphOf(args), contains('trim=start_frame=0:end_frame=1'));
    });

    test('drops audio and writes faststart h264', () {
      final args = FfmpegRenderBackend.buildFfmpegArguments(
        plan(),
        frames: 300,
        fps: 30,
        outputPath: out,
      );

      expect(args, contains('-an'));
      expect(args, contains('libx264'));
      expect(args, contains('+faststart'));
      expect(args.last, out);
    });

    test('hardware codec replaces the cpu encoder and its quality flags', () {
      final args = FfmpegRenderBackend.buildFfmpegArguments(
        plan(),
        frames: 300,
        fps: 30,
        outputPath: out,
        codec: 'h264_mediacodec',
      );

      expect(args[args.indexOf('-c:v') + 1], 'h264_mediacodec');
      // MediaCodec has no CRF or preset; passing them fails the whole encode.
      expect(args, isNot(contains('crf')));
      expect(args, isNot(contains('veryfast')));
      // It takes an average bitrate instead, scaled to the output size.
      expect(args[args.indexOf('-b:v') + 1], matches(RegExp(r'^\d+k$')));
      expect(args, containsAllInOrder(['-movflags', '+faststart']));
    });

    test('the frame graph is identical for both encoders', () {
      final hw = graphOf(FfmpegRenderBackend.buildFfmpegArguments(
        plan(),
        frames: 300,
        fps: 30,
        outputPath: out,
        codec: 'h264_mediacodec',
      ));
      final sw = graphOf(FfmpegRenderBackend.buildFfmpegArguments(
        plan(),
        frames: 300,
        fps: 30,
        outputPath: out,
      ));

      expect(hw, sw);
    });

    test('rounds a fractional frame rate for the fps filter', () {
      final args = FfmpegRenderBackend.buildFfmpegArguments(
        plan(),
        frames: 300,
        fps: 29.970029970029966,
        outputPath: out,
      );

      expect(graphOf(args), contains('fps=30'));
    });
  });
}
