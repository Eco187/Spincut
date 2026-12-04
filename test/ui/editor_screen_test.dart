import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/capture/aspect_preset.dart';
import 'package:spincut/capture/capture_setup.dart';
import 'package:spincut/edit_plan/clip_metadata.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/edit_plan/motion_sequence.dart';
import 'package:spincut/edit_plan/style.dart';
import 'package:spincut/render/render_backend.dart';
import 'package:spincut/ui/screens/editor_screen.dart';
import 'package:spincut/ui/widgets/editor_controls.dart';
import 'package:spincut/ui/widgets/style_panel.dart';
import 'package:spincut/ui/widgets/timeline.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_video_player_platform.dart';

/// Stands in for FFmpeg so the widget wiring can be tested without a codec.
class _FakeBackend implements RenderBackend {
  _FakeBackend(this._file);

  final File _file;
  EditPlan? lastPlan;
  int renderCount = 0;

  @override
  Future<File> render(
    EditPlan plan, {
    RenderProgressCallback? onProgress,
  }) async {
    lastPlan = plan;
    renderCount++;
    onProgress?.call(0.5);
    return _file;
  }
}

/// Blocks so a test can watch the screen while an encode is still running.
class _PendingBackend implements RenderBackend {
  final Completer<File> completion = Completer<File>();

  @override
  Future<File> render(EditPlan plan, {RenderProgressCallback? onProgress}) =>
      completion.future;
}

void main() {
  const threeSeconds = ClipMetadata(durationMs: 3000, fps: 30);
  late FakeVideoPlayerPlatform platform;

  /// A song already sitting in app storage, as an event would hand it over. The
  /// import itself belongs to the event sheet's tests, not here.
  String eventSong(String name) {
    final file =
        File('${Directory.systemTemp.path}/spincut-editor-test/Music/$name')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1, 2, 3]);
    return file.path;
  }

  /// Pumps fixed slices until the finished result is on screen. The editor's
  /// playhead ticker repaints forever once a clip is loaded, so pumpAndSettle
  /// has no "settled" state to wait for here.
  Future<void> waitForResult(WidgetTester tester) async {
    for (
      var i = 0;
      i < 40 && find.text('SAVE & SHARE').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('SAVE & SHARE'), findsOneWidget);
  }

  setUp(() {
    platform = FakeVideoPlayerPlatform()
      ..initializedEvent = VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(milliseconds: 3000),
        size: const Size(1080, 1920),
      );
    VideoPlayerPlatform.instance = platform;
  });

  Future<void> edit(
    WidgetTester tester, {
    required CaptureSetup setup,
    required RenderBackend backend,
    EditPlan? initialPlan,
    String? existingOutputPath,
  }) async {
    final source = File('${Directory.systemTemp.path}/spincut_source.mp4')
      ..writeAsBytesSync([0]);
    await tester.pumpWidget(
      MaterialApp(
        home: EditorScreen(
          sourcePath: source.path,
          setup: setup,
          backend: backend,
          probe: (_) async => threeSeconds,
          initialPlan: initialPlan,
          existingOutputPath: existingOutputPath,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Pumps the editor and lets it settle. Opening one now auto-renders, so the
  /// screen has already moved on to the result by the time this returns — use
  /// [edit] with a [RenderBackend] that blocks to observe earlier stages.
  Future<void> pumpEditor(
    WidgetTester tester, {
    required _FakeBackend backend,
    CaptureSetup? setup,
  }) async {
    await edit(tester, setup: setup ?? const CaptureSetup(), backend: backend);
    await waitForResult(tester);
    // EDIT returns to the trim strip; the rendered file stays available for
    // saving, but the primary action becomes RENDER SPIN again.
    await tester.tap(find.text('EDIT'));
    await tester.pump();
    expect(find.byType(Timeline), findsOneWidget);
    expect(find.text('RENDER SPIN'), findsOneWidget);
  }

  /// The controls block scrolls on short screens, so a row can sit below the
  /// fold. Scrolling it in first is what a user with a smaller phone does.
  /// Fixed pumps only: the playhead ticker repaints forever, so there is no
  /// settled state for pumpAndSettle to wait for once footage is loaded.
  Future<void> tapControl(WidgetTester tester, Finder target) async {
    // A row that has not been built yet cannot be scrolled to — in that case
    // it is simply off the visible slice of a taller list, so wait for the
    // frame that lays it out before asking for it.
    for (var i = 0; i < 20 && target.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Only the controls column, never an inner horizontal chip strip:
    // ensureVisible would slide such a strip sideways and drop the tap.
    final scroller = find.descendant(
      of: find.byType(EditorControls),
      matching: find.byType(Scrollable),
    );
    if (scroller.evaluate().isNotEmpty) {
      await tester.scrollUntilVisible(target, 120, scrollable: scroller.first);
    } else {
      await tester.ensureVisible(target);
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(target);
  }

  testWidgets('opening the editor renders the spin without a tap', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/auto.mp4')
      ..writeAsBytesSync([0]);
    final backend = _PendingBackend();

    await edit(tester, setup: const CaptureSetup(), backend: backend);

    // The encode is still running: no RENDER SPIN tap was needed to start it.
    expect(find.textContaining('RENDERING BOOMERANG'), findsOneWidget);

    backend.completion.complete(output);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('SAVE & SHARE'), findsOneWidget);
  });

  testWidgets('a saved spin reopens without encoding and supports undo/redo', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/saved-output.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    const plan = EditPlan(
      sourcePath: 'saved-source.mp4',
      trimStartMs: 700,
      trimEndMs: 2300,
      effects: EffectSelection(<EffectCategory, EffectOption>{
        EffectCategory.motion: kHero,
      }),
    );

    await edit(
      tester,
      setup: const CaptureSetup(),
      backend: backend,
      initialPlan: plan,
      existingOutputPath: output.path,
    );
    await tester.pump();

    expect(backend.renderCount, 0);
    expect(find.text('EDIT'), findsOneWidget);
    await tester.tap(find.text('EDIT'));
    await tester.pump();
    var timeline = tester.widget<Timeline>(find.byType(Timeline));
    expect(timeline.startMs, 700);
    expect(timeline.endMs, 2300);

    EditorScreen.suppressTrimRerender = true;
    timeline.onChanged(0.5, 0.8);
    await tester.pump();
    timeline.onDragEnd?.call();
    await tester.pump();
    await tester.tap(find.byTooltip('Undo edit'));
    await tester.pump();
    timeline = tester.widget<Timeline>(find.byType(Timeline));
    expect(timeline.startMs, 700);
    expect(timeline.endMs, 2300);

    await tester.tap(find.byTooltip('Redo edit'));
    await tester.pump();
    timeline = tester.widget<Timeline>(find.byType(Timeline));
    expect(timeline.startMs, 1500);
    expect(timeline.endMs, 2400);
    EditorScreen.suppressTrimRerender = false;
  });

  testWidgets(
    'a reopened saved motion stays available after template removal',
    (tester) async {
      final output = File('${Directory.systemTemp.path}/custom-motion.mp4')
        ..writeAsBytesSync([0]);
      const motion = EffectOption(
        id: 'motion_archived',
        label: 'First Dance',
        category: EffectCategory.motion,
        passes: [EffectPass.forward, EffectPass.back],
      );
      const plan = EditPlan(
        sourcePath: 'saved-source.mp4',
        trimStartMs: 0,
        trimEndMs: 3000,
        effects: EffectSelection(<EffectCategory, EffectOption>{
          EffectCategory.motion: motion,
        }),
      );

      await edit(
        tester,
        setup: const CaptureSetup(),
        backend: _FakeBackend(output),
        initialPlan: plan,
        existingOutputPath: output.path,
      );
      await tester.pump();
      await tester.tap(find.text('EDIT'));
      await tester.pump();

      final controls = tester.widget<EditorControls>(
        find.byType(EditorControls),
      );
      expect(
        controls.catalogue.singleWhere((option) => option.id == motion.id),
        motion,
      );
    },
  );

  testWidgets('the rendered loop starts playing on its own', (tester) async {
    final output = File('${Directory.systemTemp.path}/play.mp4')
      ..writeAsBytesSync([0]);
    await edit(
      tester,
      setup: const CaptureSetup(),
      backend: _FakeBackend(output),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    // The result player is the second one created; it must be looping and
    // running, not waiting for a tap.
    expect(platform.loopingIds, contains(2));
    expect(platform.playingIds, contains(2));
  });

  testWidgets('editor shows the timeline and effect chips once metadata lands', (
    tester,
  ) async {
    final backend = _FakeBackend(File('${Directory.systemTemp.path}/spin.mp4'));
    await pumpEditor(tester, backend: backend);

    expect(find.byType(Timeline), findsOneWidget);
    // One chip per sequence in the catalogue, under a single MOTION heading.
    expect(find.text('MOTION'), findsOneWidget);
    expect(find.text('BOOMERANG F R'), findsOneWidget);
    // find.text only matches painted chips; HERO sits off the right edge of the
    // scrollable row until dragged into view.
    // Drag the chip strip itself, not a chip: the row is what scrolls, and a
    // gesture started on a label can land outside the visible slice.
    final chipStrip = find.descendant(
      of: find.byType(EditorControls),
      matching: find.byType(Scrollable),
    );
    await tester.drag(chipStrip.last, const Offset(-400, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('HERO FS FX FS'), findsOneWidget);
    // The summary names the pick and spells out its passes.
    expect(find.textContaining('Boomerang (F R)'), findsOneWidget);
  });

  testWidgets('initialised preview renders a video surface', (tester) async {
    final backend = _FakeBackend(File('${Directory.systemTemp.path}/spin.mp4'));
    await pumpEditor(tester, backend: backend);

    // The fake only reports a size via the initialized event, so a video
    // surface sized to the clip proves the player contract is really exercised.
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(
      tester.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio,
      closeTo(1080 / 1920, .001),
    );
  });

  testWidgets(
    'rendering passes the trim range and aspect output size to the backend',
    (tester) async {
      final output = File('${Directory.systemTemp.path}/spin.mp4')
        ..writeAsBytesSync([0]);
      final backend = _FakeBackend(output);
      await pumpEditor(
        tester,
        setup: const CaptureSetup(
          aspect: AspectPreset(id: 'sq', label: '1:1', width: 1, height: 1),
        ),
        backend: backend,
      );
      await tester.tap(find.text('RENDER SPIN'));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));

      final plan = backend.lastPlan!;
      expect(plan.passes.length, 2);
      expect(plan.trimStartMs, 0);
      // Default selection is the whole clip.
      expect(plan.trimEndMs, 3000);
      // 1:1 at the 1920 long edge -> square, even dimensions.
      expect(plan.outputWidth, 1920);
      expect(plan.outputHeight, 1920);
    },
  );

  /// The strip's own coordinate space, not the padded box around it. The frame
  /// is a half-grab in from each side so both trim edges stay fully grabbable.
  Rect stripRect(WidgetTester tester) {
    final outer = tester.getRect(find.byType(Timeline));
    return Rect.fromLTRB(
      outer.left + 22,
      outer.top + 10,
      outer.right - 22,
      outer.bottom - 10,
    );
  }

  /// Grabs a trim edge and drags it [fraction] of the strip's width. Touch slop
  /// means the first move is swallowed, so the result lands slightly short.
  Future<void> dragEdge(
    WidgetTester tester, {
    required bool rightEdge,
    required double fraction,
    bool reRender = true,
  }) async {
    final strip = stripRect(tester);
    final start = rightEdge ? strip.centerRight : strip.centerLeft;
    // A drag that does not re-render leaves the source preview on screen, so
    // the test can keep driving it.
    EditorScreen.suppressTrimRerender = !reRender;
    addTearDown(() => EditorScreen.suppressTrimRerender = false);
    await tester.dragFrom(start, Offset(strip.width * fraction, 0));
    if (reRender) {
      // The changed selection makes the finished spin stale, which re-renders
      // on its own — pumpAndSettle would wait forever on the playhead ticker.
      await waitForResult(tester);
    } else {
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
    }
  }

  testWidgets('dragging the right handle shortens the rendered range', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/trim.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);
    await dragEdge(tester, rightEdge: true, fraction: -0.5);

    final plan = backend.lastPlan!;
    expect(plan.trimStartMs, 0);
    expect(plan.trimEndMs, closeTo(1500, 120));
  });

  testWidgets('dragging the left handle trims the head', (tester) async {
    final output = File('${Directory.systemTemp.path}/head.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);
    // The default selection is the whole clip, so this grabs the left handle
    // while it sits at fraction 0 — the position that used to be ungrabbable.
    await dragEdge(tester, rightEdge: false, fraction: 0.25);

    final plan = backend.lastPlan!;
    expect(plan.trimStartMs, closeTo(750, 120));
    expect(plan.trimEndMs, 3000);
  });

  testWidgets('the playhead does not block the trim edge it rests on', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/ph.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);
    // Playback starts at frame zero, so the playhead sits exactly under the
    // left handle. It must stay a pure marker and leave the handle grabbable.
    final strip = stripRect(tester);
    final g = await tester.startGesture(Offset(strip.left, strip.center.dy));
    for (var step = 1; step <= 4; step++) {
      await g.moveTo(Offset(strip.left + step * 30.0, strip.center.dy));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await waitForResult(tester);

    expect(backend.lastPlan!.trimStartMs, greaterThan(0));
  });

  testWidgets('tapping the strip scrubs the preview', (tester) async {
    final backend = _FakeBackend(
      File('${Directory.systemTemp.path}/scrub.mp4'),
    );
    await pumpEditor(tester, backend: backend);
    final strip = stripRect(tester);
    await tester.tapAt(Offset(strip.center.dx, strip.center.dy));
    await tester.pump();

    // The scrub target is the source player, created first; the auto-rendered
    // result owns the later id.
    expect(platform.positions[1], const Duration(milliseconds: 1500));
  });

  testWidgets('FREE aspect falls back to the default vertical frame', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/free.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await edit(
      tester,
      setup: const CaptureSetup(aspect: AspectPreset.free),
      backend: backend,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    // The auto-render already ran; its plan carries the fallback size.
    expect(backend.lastPlan!.outputWidth, 1080);
    expect(backend.lastPlan!.outputHeight, 1920);
  });

  testWidgets('picking a ramp sequence reaches the plan', (tester) async {
    final output = File('${Directory.systemTemp.path}/rev.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);

    await tapControl(tester, find.text('HERO FS FX FS'));
    await waitForResult(tester);

    final plan = backend.lastPlan!;
    expect(plan.effects[EffectCategory.motion]?.id, 'hero');
    // slow-fast-slow, all forwards: three passes, two distinct rates.
    expect(plan.passes.map((p) => p.speedFactor), [0.6, 1.5, 0.6]);
    expect(plan.effects.reverseLegs, 0);
  });

  testWidgets('building a dynamic motion sequence reaches the plan', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/sequence.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);

    // The authored routine lives just above the quick-pick chips.
    await tapControl(tester, find.text('CREATE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('MOTION SEQUENCE'), findsOneWidget);

    // The sheet opens on Smooth Flow's forward/reverse/forward preset.
    final apply = find.textContaining('APPLY');
    await tester.ensureVisible(apply);
    await tester.pump();
    await tester.tap(apply);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('EDIT'), findsWidgets);
    expect(find.text('F 2.5s'), findsOneWidget);

    // Applying the routine marks the finished spin stale, which auto-renders.
    await waitForResult(tester);

    final plan = backend.lastPlan!;
    expect(plan.sequence, isNotNull);
    expect(plan.sequence!.phases.map((p) => p.reverse), [false, true, false]);
    expect(plan.sequence!.totalDurationMs, 7000);
  });

  testWidgets('re-tapping the active motion chip keeps a motion pick', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/keep.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);

    // Motion is the spin itself, so clearing it is not offered — the default
    // boomerang must survive a re-tap of the already-selected chip.
    await tapControl(tester, find.text('BOOMERANG F R'));
    await tester.pump();
    // Nothing changed, so nothing re-renders: still on the trim stage, and
    // the manual button remains the way to force a fresh encode.
    expect(find.text('RENDER SPIN'), findsOneWidget);
    await tapControl(tester, find.text('RENDER SPIN'));
    await waitForResult(tester);

    expect(backend.lastPlan!.passes.length, 2);
  });

  testWidgets(
    'tapping the video plays and the ticker wraps at the trimmed end',
    (tester) async {
      final backend = _FakeBackend(
        File('${Directory.systemTemp.path}/loop.mp4'),
      );
      await pumpEditor(tester, backend: backend);
      // Trim the tail to about 1.5s, then start playing from the head of the clip.
      await dragEdge(tester, rightEdge: true, fraction: -0.5, reRender: false);
      // Tap the video surface itself; the wrapper around it is wider than the
      // 9:16 frame, and its corners fall outside the clip.
      await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
      await tester.pump();

      // Let fake playback run past the discarded tail; the ticker must keep
      // rewinding to the selection start instead of drifting to 3s.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        platform.positions[platform.createdCount]!,
        lessThan(const Duration(seconds: 2)),
      );
    },
  );

  testWidgets('result preview plays on loop once a render finishes', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/done.mp4')
      ..writeAsBytesSync([0]);
    final backend = _PendingBackend();
    await edit(tester, setup: const CaptureSetup(), backend: backend);

    // Auto-render is in flight; nothing has been created for the result yet.
    expect(find.textContaining('RENDERING BOOMERANG'), findsOneWidget);
    final playersBefore = platform.createdCount;

    backend.completion.complete(output);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(find.text('SAVE & SHARE'), findsOneWidget);
    // The finished clip gets its own player, initialised and set to loop.
    expect(platform.createdCount, playersBefore + 1);
    expect(platform.loopingIds, contains(platform.createdCount));
  });

  testWidgets('the editor offers no per-clip music or frame controls', (
    tester,
  ) async {
    final backend = _FakeBackend(File('${Directory.systemTemp.path}/bare.mp4'));
    await pumpEditor(tester, backend: backend);

    // Those rows moved to event setup: re-asking between guests is what the
    // old flow got wrong.
    expect(find.text('ADD MUSIC'), findsNothing);
    expect(find.byType(FramePicker), findsNothing);
    expect(find.textContaining('From the event:'), findsOneWidget);
  });

  testWidgets('an event song and border reach the plan untouched', (
    tester,
  ) async {
    final output = File('${Directory.systemTemp.path}/inherit.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    final song = eventSong('party.mp3');

    await edit(
      tester,
      setup: CaptureSetup(
        music: AudioTrack(
          sourcePath: song,
          trimStartMs: 1000,
          trimEndMs: 9000,
          volume: 0.8,
          loop: false,
        ),
        frame: FrameStyle.presets[1],
      ),
      backend: backend,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    // The auto-rendered plan carries exactly what the event said.
    final music = backend.lastPlan!.music!;
    expect(music.sourcePath, song);
    expect(music.trimStartMs, 1000);
    expect(music.trimEndMs, 9000);
    expect(music.volume, 0.8);
    expect(music.loop, isFalse);
    expect(backend.lastPlan!.frame.id, 'white');
  });

  testWidgets('an event routine reaches every new clip', (tester) async {
    final output = File('${Directory.systemTemp.path}/routine.mp4')
      ..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);

    await edit(
      tester,
      setup: const CaptureSetup(
        sequence: kPulseSequence,
        sequencePresets: [
          MotionPreset(id: 'seq_1', name: 'Midnight', sequence: kPartySequence),
        ],
      ),
      backend: backend,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(backend.lastPlan!.sequence, kPulseSequence);
    // The card names the inherited routine, so the editor never hides it.
    expect(find.textContaining('Dynamic Pulse'), findsWidgets);
  });

  // One planned night, many guests. A widget test cannot pump a second
  // MaterialApp over the first — the element tree is reused and initState never
  // runs again — so each clip gets its own test and the resulting plans are
  // compared through this map instead.
  final inheritedPlans = <String, EditPlan>{};

  Future<void> recordInheritedLook(
    WidgetTester tester,
    String key,
    File output,
  ) async {
    final backend = _FakeBackend(output);
    await edit(
      tester,
      setup: CaptureSetup(
        music: AudioTrack(
          sourcePath: eventSong('night.mp3'),
          trimStartMs: 0,
          trimEndMs: 12000,
        ),
        frame: FrameStyle.presets[2],
        aspect: AspectPreset.full,
      ),
      backend: backend,
    );
    await waitForResult(tester);
    inheritedPlans[key] = backend.lastPlan!;
  }

  testWidgets('first clip of an event renders with the planned look', (
    tester,
  ) async {
    await recordInheritedLook(
      tester,
      'one',
      File('${Directory.systemTemp.path}/one.mp4')..writeAsBytesSync([0]),
    );
    final plan = inheritedPlans['one']!;
    expect(plan.music!.sourcePath, endsWith('night.mp3'));
    expect(plan.frame.id, 'black');
    expect(plan.outputWidth, 1080);
    expect(plan.outputHeight, 1920);
  });

  testWidgets('second clip inherits the same look as the first', (
    tester,
  ) async {
    await recordInheritedLook(
      tester,
      'two',
      File('${Directory.systemTemp.path}/two.mp4')..writeAsBytesSync([0]),
    );
    final one = inheritedPlans['one'];
    if (one == null) {
      throw StateError('run the first-clip test before this one');
    }
    final two = inheritedPlans['two']!;

    // Two different clips, one planned night: identical music, frame and size.
    expect(two.music, one.music);
    expect(two.frame.id, one.frame.id);
    expect(two.outputWidth, one.outputWidth);
    expect(two.outputHeight, one.outputHeight);
  });
}
