import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/edit_plan_validation.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/edit_plan/style.dart';
import 'package:spincut/render/ffmpeg_render_backend.dart';

/// The sentinel EditPlan.copyWith accepts to clear an optional track. It must
/// be the library's own private constant — a fresh Object() is a different
/// value and would count as "set", not "clear".
final Object _clear = EditPlan.clearOptional;

void main() {
  const source = '/tmp/clip.mp4';
  const musicPath = '/tmp/song.mp3';
  const logoPath = '/tmp/logo.png';
  const out = '/tmp/out.mp4';

  EditPlan plan({
    int startMs = 0,
    int endMs = 2000,
    EffectOption effect = kBoomerang,
    FrameStyle frame = FrameStyle.none,
    AudioTrack? music,
    OverlayStyle overlay = OverlayStyle.none,
  }) => EditPlan(
    sourcePath: source,
    trimStartMs: startMs,
    trimEndMs: endMs,
    effects: EffectSelection.of([effect]),
    frame: frame,
    music: music,
    overlay: overlay,
  );

  List<RenderPart> partsOf(
    EditPlan editPlan, {
    int frames = 300,
    double fps = 30,
  }) => FfmpegRenderBackend.buildRenderParts(
    editPlan,
    frames: frames,
    fps: fps,
    outputPath: out,
  );

  void expectGraphWellFormed(String graph) {
    for (final chain in graph.split(';').where((c) => c.trim().isNotEmpty)) {
      expect(
        RegExp(r'^\[[^\]]+\]').hasMatch(chain),
        isTrue,
        reason: 'chain does not start with an input label: $chain',
      );
    }
  }

  final audioTrack = AudioTrack(
    sourcePath: musicPath,
    trimStartMs: 5000,
    trimEndMs: 17000,
    volume: 0.8,
  );

  /// A wide logo (4:1) so its height cannot be mistaken for a square's, placed
  /// at a known offset from the default so a wrong anchor or a wrong fraction
  /// shows up as a different number rather than a plausible one.
  const logo = OverlayStyle(
    sourcePath: logoPath,
    anchor: OverlayAnchor.bottomRight,
    xOffset: 0.5,
    yOffset: 0.25,
    widthScale: 0.2,
    opacity: 0.5,
    aspect: 4.0,
  );

  group('frame overlay', () {
    test('no frame leaves the leg chain exactly as before', () {
      final graph = partsOf(plan(effect: kForward)).single.graph;

      expect(graph, endsWith('fps=30[outv]'));
      expect(graph, isNot(contains('pad=')));
    });

    test('a framed boomerang bakes the border into every part', () {
      final parts = partsOf(
        plan(effect: kBoomerang, frame: FrameStyle.presets[1]),
      );

      expect(parts, hasLength(2));
      for (final part in parts) {
        expect(part.graph, contains('pad=w=1080:h=1920'));
        expect(part.graph, contains('drawbox='));
        expect(part.graph, endsWith('[outv]'));
        expectGraphWellFormed(part.graph);
      }
    });

    test('a dark frame gets a light hairline instead', () {
      final stages = FfmpegRenderBackend.frameOverlayStages(
        FrameStyle(id: 'black', label: 'Black', colorHex: '#141414'),
        1080,
        1920,
      );

      expect(stages.last, contains('color=0xffffff'));
    });

    test('outline off drops the drawbox stage', () {
      final stages = FfmpegRenderBackend.frameOverlayStages(
        const FrameStyle(
          id: 'plain',
          label: 'Plain',
          colorHex: '#FFFFFF',
          outline: false,
        ),
        1080,
        1920,
      );

      expect(stages, hasLength(4));
      expect(stages.join(','), isNot(contains('drawbox')));
    });

    test('forward-only single graph appends the overlay after concat', () {
      final graph = partsOf(plan(effect: kHero, frame: FrameStyle.presets[4]))
          .single
          .graph;

      expect(graph, contains('concat=n=3:v=1:a=0'));
      expect(graph, contains('pad=w=1080:h=1920:x=86:y=86:color=0xb8f36b'));
      expect(graph, endsWith('[outv]'));
      expectGraphWellFormed(graph);
    });
  });

  group('music', () {
    test('the audio chain trims, loops, pads and caps at the spin length', () {
      final stages = FfmpegRenderBackend.audioChainStages(audioTrack, 4000);

      expect(stages.first, startsWith('atrim=start=5.0:end=17.0'));
      expect(stages, contains('asetpts=PTS-STARTPTS'));
      // aloop size covers the whole video duration in samples at 44.1 kHz.
      expect(stages[2], contains('aloop=loop=-1:size=${(4 * 44100).ceil()}'));
      expect(stages, contains('apad'));
      expect(stages, contains('atrim=end=4.0'));
      expect(stages.last, contains('volume=0.800'));
    });

    test('fades follow the selected spin duration', () {
      final stages = FfmpegRenderBackend.audioChainStages(
        audioTrack.copyWith(fadeInMs: 500, fadeOutMs: 1000),
        4000,
      );

      expect(stages.last, contains('volume=0.800,afade=t=in:st=0:d=0.5'));
      expect(stages.last, contains('afade=t=out:st=3.0:d=1.0'));
    });

    test('a fade longer than the spin is omitted', () {
      final stages = FfmpegRenderBackend.audioChainStages(
        audioTrack.copyWith(fadeOutMs: 5000),
        4000,
      );

      expect(stages.join(','), isNot(contains('afade=t=out')));
    });

    test('loop off keeps apad but skips aloop', () {
      final stages = FfmpegRenderBackend.audioChainStages(
        audioTrack.copyWith(loop: false),
        4000,
      );

      expect(stages.join(','), isNot(contains('aloop')));
      expect(stages, contains('apad'));
    });

    test('a forward-only spin mixes music inside the one graph', () {
      final args = partsOf(plan(effect: kForward, music: audioTrack))
          .single
          .arguments;

      expect(args, containsAllInOrder(['-i', source]));
      expect(args, containsAllInOrder(['-i', musicPath]));
      expect(args, containsAllInOrder(['-map', '[outv]', '-map', '[outa]']));
      expect(args, isNot(contains('-an')));
      expect(args, containsAllInOrder(['-c:a', 'aac']));
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, contains('[1:a]atrim=start=5.0:end=17.0'));
      expect(graph, endsWith('[outa]'));
      expectGraphWellFormed(graph);
    });

    // The concat demuxer splices video-only streams, so a multi-pass spin with
    // music cannot carry audio through the stitch; it must split into silent
    // parts whose mux pass lays the song over the joined video once.
    test(
      'a hero spin with music splits into silent parts for the mux pass',
      () {
        final parts = partsOf(plan(effect: kHero, music: audioTrack));

        expect(parts, hasLength(3));
        for (final part in parts) {
          expect(part.partName, endsWith('.ts'));
          expect(part.arguments, contains('-an'));
          expect(part.graph, isNot(contains('[1:a]')));
        }
      },
    );

    test('a plain boomerang with music still splits — audio rides the mux', () {
      final parts = partsOf(plan(music: audioTrack));

      expect(parts, hasLength(2));
      expect(parts.every((p) => p.partName.isNotEmpty), isTrue);
    });

    // A reversed leg already runs through the stitch, so its music rides the
    // mux pass over the joined part rather than a second graph.
    test('a single reverse leg with music splits for the mux pass', () {
      final parts = partsOf(plan(effect: kReverse, music: audioTrack));

      expect(parts, hasLength(1));
      expect(parts.single.partName, endsWith('.ts'));
      expect(parts.single.arguments, contains('-an'));
      expect(parts.single.graph, isNot(contains('[1:a]')));
    });

    test('mux arguments lay one track across the stitched spin', () {
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan(effect: kBoomerang, music: audioTrack),
        const MediaInfo(frames: 300, fps: 30),
        '/tmp/stitched.mp4',
        out,
      );

      expect(
        args,
        containsAllInOrder(['-i', '/tmp/stitched.mp4', '-i', musicPath]),
      );
      expect(args, containsAllInOrder(['-map', '0:v', '-map', '[outa]']));
      expect(
        args,
        containsAllInOrder(['-c:a', 'aac', '-b:a', '192k', '-ar', '44100']),
      );
      // Music is the only extra, so the joined video is copied, not re-encoded.
      expect(args, containsAllInOrder(['-c:v', 'copy']));
      expect(args, containsAllInOrder(['-movflags', '+faststart']));
      expect(args.last, out);
    });

    test('a framed spin is stitched without a second encode', () {
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan(effect: kBoomerang, frame: FrameStyle.presets[1]),
        const MediaInfo(frames: 300, fps: 30),
        '/tmp/stitched.mp4',
        out,
      );

      // The border is already in the parts, so this pass copies the video
      // instead of decoding and re-encoding the whole spin to draw it.
      expect(args, isNot(contains('-vf')));
      expect(args, containsAllInOrder(['-c:v', 'copy']));
      expect(args, contains('-an'));
    });
  });

  group('logo overlay', () {
    test('no logo leaves the graph and inputs untouched', () {
      final part = partsOf(plan(effect: kForward)).single;

      expect(part.graph, isNot(contains('overlay=')));
      expect(part.arguments.where((a) => a == '-i'), hasLength(1));
    });

    // A still image costs one decode per process, so on the stitch path it is
    // composited once over the joined spin instead of in every window.
    test('a forward-only spin composites the logo inside its one graph', () {
      final args = partsOf(plan(effect: kForward, overlay: logo))
          .single
          .arguments;

      expect(args, containsAllInOrder(['-i', source, '-i', logoPath]));
      final graph = args[args.indexOf('-filter_complex') + 1];
      // 0.2 * 1080 = 216 wide, at aspect 4 that is 54 tall. The free box is
      // 864x1866; bottom-right at x .5 / y .25 lands at 432, 1400.
      expect(
        graph,
        contains(
          '[1:v]scale=216x54,format=rgba,'
          'colorchannelmixer=aa=0.500[wm];'
          '[vbase][wm]overlay=x=432:y=1400,format=yuv420p[outv]',
        ),
      );
      expectGraphWellFormed(graph);
    });

    test('a boomerang with a logo stitches silent parts for the mux pass', () {
      final parts = partsOf(plan(overlay: logo));

      expect(parts, hasLength(2));
      for (final part in parts) {
        expect(part.partName, endsWith('.ts'));
        expect(part.graph, isNot(contains('overlay=')));
        // Only the source is read here — the image belongs to the second pass.
        expect(part.arguments.where((a) => a == '-i'), hasLength(1));
      }
    });

    // One forward leg is one FFmpeg process, so the image rides its graph and
    // no stitch or mux pass is needed at all.
    test('a single forward leg with a logo stays one graph', () {
      final parts = partsOf(plan(effect: kForward, overlay: logo));

      expect(parts.single.partName, isEmpty);
      expect(parts.single.graph, contains('overlay='));
    });

    test('the mux pass lays the logo over the stitched spin', () {
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan(overlay: logo),
        const MediaInfo(frames: 300, fps: 30),
        '/tmp/stitched.mp4',
        out,
      );

      expect(
        args,
        containsAllInOrder(['-i', '/tmp/stitched.mp4', '-i', logoPath]),
      );
      expect(args, containsAllInOrder(['-map', '[outv]']));
      expect(args, contains('-an'));
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, startsWith('[0:v]null[vbase];[1:v]scale=216x54'));
      expect(graph, contains('overlay=x=432:y=1400,format=yuv420p[outv]'));
    });

    // The border is baked into the parts now, so the mux graph only draws the
    // logo — it must not pad the picture a second time.
    test('a framed spin with a logo keeps the border out of the mux graph', () {
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan(overlay: logo, frame: FrameStyle.presets[1]),
        const MediaInfo(frames: 300, fps: 30),
        '/tmp/stitched.mp4',
        out,
      );

      expect(args, isNot(contains('-vf')));
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, isNot(contains('pad=')));
      expect(graph, startsWith('[0:v]null[vbase];'));
      expect(graph, contains('overlay=x=432:y=1400,format=yuv420p[outv]'));
    });

    // Adding a picture must not move the song off the slot its chain names.
    test('a logo takes slot 1 and pushes music to 2', () {
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan(music: audioTrack, overlay: logo),
        const MediaInfo(frames: 300, fps: 30),
        '/tmp/stitched.mp4',
        out,
      );

      expect(
        args,
        containsAllInOrder([
          '-i',
          '/tmp/stitched.mp4',
          '-i',
          logoPath,
          '-i',
          musicPath,
        ]),
      );
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, contains('[2:a]atrim=start=5.0:end=17.0'));
      expect(graph, isNot(contains('[1:a]')));
    });

    test('without a logo the song keeps the slot it always had', () {
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan(music: audioTrack),
        const MediaInfo(frames: 300, fps: 30),
        '/tmp/stitched.mp4',
        out,
      );

      expect(
        args,
        containsAllInOrder(['-i', '/tmp/stitched.mp4', '-i', musicPath]),
      );
      expect(args[args.indexOf('-filter_complex') + 1], contains('[1:a]atrim'));
    });

    test('an opaque watermark still fades through alpha', () {
      final chain = FfmpegRenderBackend.logoFilterChain(
        const OverlayStyle(sourcePath: logoPath, opacity: 0.25),
        1,
        1080,
        1920,
      );

      expect(chain, contains('format=rgba,colorchannelmixer=aa=0.250'));
    });

    test('every anchor puts the box where its name says', () {
      ({int x, int y}) place(OverlayAnchor anchor) => const OverlayStyle(
        sourcePath: logoPath,
        widthScale: 0.2,
        xOffset: 0.0,
        yOffset: 0.0,
        aspect: 4.0,
      ).copyWith(anchor: anchor).position(1080, 1920);

      // 216x54 image, so the free box is 864x1866. With zero inset each corner
      // is flush, and the middle row/column sit at half the box.
      expect(place(OverlayAnchor.topLeft), (x: 0, y: 0));
      expect(place(OverlayAnchor.topRight), (x: 864, y: 0));
      expect(place(OverlayAnchor.bottomLeft), (x: 0, y: 1866));
      expect(place(OverlayAnchor.bottomRight), (x: 864, y: 1866));
      expect(place(OverlayAnchor.center), (x: 432, y: 933));
    });

    test('dragging chooses the nearest anchor and stays on canvas', () {
      const style = OverlayStyle(
        sourcePath: logoPath,
        widthScale: 0.2,
        aspect: 4.0,
      );

      final topLeft = style.moveTo(-50, -80, 1080, 1920);
      expect(topLeft.anchor, OverlayAnchor.topLeft);
      expect(topLeft.position(1080, 1920), (x: 0, y: 0));

      final bottomRight = style.moveTo(5000, 5000, 1080, 1920);
      expect(bottomRight.anchor, OverlayAnchor.bottomRight);
      expect(bottomRight.position(1080, 1920), (x: 864, y: 1866));

      final middle = style.moveTo(432, 933, 1080, 1920);
      expect(middle.anchor, OverlayAnchor.center);
      expect(middle.position(1080, 1920), (x: 432, y: 933));
    });

    test('an offset slides inward from the anchored edge', () {
      // Same corner, full inset: flush right becomes flush left, flush bottom
      // becomes flush top — fractions can never push the mark off-canvas.
      ({int x, int y}) place(double x, double y) => OverlayStyle(
        sourcePath: logoPath,
        anchor: OverlayAnchor.bottomRight,
        xOffset: x,
        yOffset: y,
        widthScale: 0.2,
        aspect: 4.0,
      ).position(1080, 1920);

      expect(place(0.0, 0.0), (x: 864, y: 1866));
      expect(place(1.0, 1.0), (x: 0, y: 0));
    });

    test('a rounded height stays on an even pixel', () {
      // 216 / 7 = 30.857… — an odd height would break yuv420p and shift the
      // bottom-anchored box by a pixel between preview and render.
      const style = OverlayStyle(
        sourcePath: logoPath,
        widthScale: 0.2,
        aspect: 7.0,
      );
      final geometry = style.geometry(1080, 1920);

      expect(geometry.imgW, 216);
      expect(geometry.imgH % 2, 0);
    });
  });

  group('validation', () {
    test('a clean plan with music and frame passes', () {
      expect(
        validateEditPlan(
          plan(
            effect: kForward,
            music: audioTrack,
            frame: FrameStyle.presets[1],
          ),
          sourceDurationMs: 5000,
          musicDurationMs: 30000,
        ),
        isEmpty,
      );
    });

    test('music running past the song is rejected', () {
      final errors = validateEditPlan(
        plan(effect: kForward, music: audioTrack),
        sourceDurationMs: 5000,
        musicDurationMs: 10000,
      );

      expect(errors, contains('Music end cannot exceed the song duration.'));
    });

    test('inverted or zero-length music selection is rejected', () {
      expect(
        validateEditPlan(
          plan(
            effect: kForward,
            music: audioTrack.copyWith(trimStartMs: 9000, trimEndMs: 9000),
          ),
          sourceDurationMs: 5000,
        ),
        contains('Music end must be greater than music start.'),
      );
    });

    test('volume outside 0..1 is rejected', () {
      expect(
        validateEditPlan(
          plan(effect: kForward, music: audioTrack.copyWith(volume: 1.5)),
          sourceDurationMs: 5000,
        ),
        contains('Music volume must be between 0 and 1.'),
      );
    });

    test('a frame thick enough to eat the picture is rejected', () {
      expect(
        validateEditPlan(
          plan(
            effect: kForward,
            frame: const FrameStyle(
              id: 'fat',
              label: 'Fat',
              colorHex: '#FFFFFF',
              thicknessRatio: 0.49,
            ),
          ),
          sourceDurationMs: 5000,
        ),
        contains('Frame leaves no room for the video.'),
      );
    });
  });

  group('model', () {
    test('copyWith clears music only via the sentinel', () {
      final withMusic = plan(music: audioTrack);
      expect(
        withMusic.copyWith(frame: FrameStyle.presets[1]).music,
        audioTrack,
      );
      final probe = withMusic.copyWith(music: null);
      expect(probe.music, isNotNull);
      expect(withMusic.copyWith(music: _clear).music, isNull);
    });

    test('estimated output duration ignores music', () {
      // Unquantised: no probe passed, so the continuous figure is what a
      // pre-render UI has to show. Hero's three passes tile the selection once,
      // so 30% + 40% + 30% of it plays at their own rates.
      expect(
        plan(effect: kHero, music: audioTrack).estimatedOutputDurationMs(0, 0),
        (2000 * 0.3 / 0.6 + 2000 * 0.4 / 1.5 + 2000 * 0.3 / 0.6).round(),
      );
    });

    test('the estimate matches the frames the renderer emits', () {
      const info = MediaInfo(frames: 300, fps: 30);
      // A boomerang over 2 s plays 60 frames forward and 59 in reverse; the apex
      // frame belongs to both legs but must be shown once.
      expect(
        plan(effect: kBoomerang)
            .estimatedOutputDurationMs(info.frames, info.fps),
        ((60 + 59) / 30 * 1000).round(),
      );
      // A sub-second trim no longer collapses to nothing: the resample runs
      // across the whole leg, so 15 frames at 30 fps still give 15 output
      // frames — counting only whole source seconds reported zero here.
      expect(
        plan(
          effect: kBoomerang,
          endMs: 500,
        ).estimatedOutputDurationMs(info.frames, info.fps),
        ((15 + 14) / 30 * 1000).round(),
      );
    });
  });
}
