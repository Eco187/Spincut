import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/capture/aspect_preset.dart';
import 'package:spincut/capture/capture_setup.dart';
import 'package:spincut/edit_plan/clip_metadata.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/render/render_backend.dart';
import 'package:spincut/ui/screens/editor_screen.dart';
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
  Future<File> render(EditPlan plan, {RenderProgressCallback? onProgress}) async {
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
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('SAVE & SHARE'), findsOneWidget);
    // EDIT returns to the trim strip; the rendered file stays available for
    // saving, but the primary action becomes RENDER SPIN again.
    await tester.tap(find.text('EDIT'));
    await tester.pump();
    expect(find.byType(Timeline), findsOneWidget);
    expect(find.text('RENDER SPIN'), findsOneWidget);
  }

  testWidgets('opening the editor renders the spin without a tap', (tester) async {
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

  testWidgets('editor shows the timeline and effect chips once metadata lands', (tester) async {
    final backend = _FakeBackend(File('${Directory.systemTemp.path}/spin.mp4'));
    await pumpEditor(tester, backend: backend);

    expect(find.byType(Timeline), findsOneWidget);
    // One chip per sequence in the catalogue, under a single MOTION heading.
    expect(find.text('MOTION'), findsOneWidget);
    expect(find.text('BOOMERANG F R'), findsOneWidget);
    // find.text only matches painted chips; HERO sits off the right edge of the
    // scrollable row until dragged into view.
    await tester.drag(find.text('BOOMERANG F R'), const Offset(-400, 0));
    await tester.pumpAndSettle();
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
    expect(tester.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio, closeTo(1080 / 1920, .001));
  });

  testWidgets('rendering passes the trim range and aspect output size to the backend', (tester) async {
    final output = File('${Directory.systemTemp.path}/spin.mp4')..writeAsBytesSync([0]);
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
  });

  /// The strip's own coordinate space, not the padded box around it. The frame
  /// is a half-grab in from each side so both trim edges stay fully grabbable.
  Rect stripRect(WidgetTester tester) {
    final outer = tester.getRect(find.byType(Timeline));
    return Rect.fromLTRB(outer.left + 22, outer.top + 10, outer.right - 22, outer.bottom - 10);
  }

  /// Grabs a trim edge and drags it [fraction] of the strip's width. Touch slop
  /// means the first move is swallowed, so the result lands slightly short.
  Future<void> dragEdge(
    WidgetTester tester, {
    required bool rightEdge,
    required double fraction,
  }) async {
    final strip = stripRect(tester);
    final start = rightEdge ? strip.centerRight : strip.centerLeft;
    await tester.dragFrom(start, Offset(strip.width * fraction, 0));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  }

  testWidgets('dragging the right handle shortens the rendered range', (tester) async {
    final output = File('${Directory.systemTemp.path}/trim.mp4')..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);
    await dragEdge(tester, rightEdge: true, fraction: -0.5);

    await tester.tap(find.text('RENDER SPIN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    final plan = backend.lastPlan!;
    expect(plan.trimStartMs, 0);
    expect(plan.trimEndMs, closeTo(1500, 120));
  });

  testWidgets('dragging the left handle trims the head', (tester) async {
    final output = File('${Directory.systemTemp.path}/head.mp4')..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);
    // The default selection is the whole clip, so this grabs the left handle
    // while it sits at fraction 0 — the position that used to be ungrabbable.
    await dragEdge(tester, rightEdge: false, fraction: 0.25);

    await tester.tap(find.text('RENDER SPIN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    final plan = backend.lastPlan!;
    expect(plan.trimStartMs, closeTo(750, 120));
    expect(plan.trimEndMs, 3000);
  });

  testWidgets('the playhead does not block the trim edge it rests on', (tester) async {
    final output = File('${Directory.systemTemp.path}/ph.mp4')..writeAsBytesSync([0]);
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
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    await tester.tap(find.text('RENDER SPIN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(backend.lastPlan!.trimStartMs, greaterThan(0));
  });

  testWidgets('tapping the strip scrubs the preview', (tester) async {
    final backend = _FakeBackend(File('${Directory.systemTemp.path}/scrub.mp4'));
    await pumpEditor(tester, backend: backend);
    final strip = stripRect(tester);
    await tester.tapAt(Offset(strip.center.dx, strip.center.dy));
    await tester.pump();

    // The scrub target is the source player, created first; the auto-rendered
    // result owns the later id.
    expect(platform.positions[1], const Duration(milliseconds: 1500));
  });

  testWidgets('FREE aspect falls back to the default vertical frame', (tester) async {
    final output = File('${Directory.systemTemp.path}/free.mp4')..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await edit(tester, setup: const CaptureSetup(aspect: AspectPreset.free), backend: backend);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    // The auto-render already ran; its plan carries the fallback size.
    expect(backend.lastPlan!.outputWidth, 1080);
    expect(backend.lastPlan!.outputHeight, 1920);
  });

  testWidgets('picking a ramp sequence reaches the plan', (tester) async {
    final output = File('${Directory.systemTemp.path}/rev.mp4')..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);

    await tester.drag(find.text('BOOMERANG F R'), const Offset(-400, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('HERO FS FX FS'));
    await tester.pump();
    await tester.tap(find.text('RENDER SPIN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    final plan = backend.lastPlan!;
    expect(plan.effects[EffectCategory.motion]?.id, 'hero');
    // slow-fast-slow, all forwards: three passes, two distinct rates.
    expect(plan.passes.map((p) => p.speedFactor), [0.6, 1.5, 0.6]);
    expect(plan.effects.reverseLegs, 0);
  });

  testWidgets('re-tapping the active motion chip keeps a motion pick', (tester) async {
    final output = File('${Directory.systemTemp.path}/keep.mp4')..writeAsBytesSync([0]);
    final backend = _FakeBackend(output);
    await pumpEditor(tester, backend: backend);

    // Motion is the spin itself, so clearing it is not offered — the default
    // boomerang must survive a re-tap of the already-selected chip.
    await tester.tap(find.text('BOOMERANG F R'));
    await tester.pump();
    await tester.tap(find.text('RENDER SPIN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(backend.lastPlan!.passes.length, 2);
  });

  testWidgets('tapping the video plays and the ticker wraps at the trimmed end', (tester) async {
    final backend = _FakeBackend(File('${Directory.systemTemp.path}/loop.mp4'));
    await pumpEditor(tester, backend: backend);
    // Trim the tail to about 1.5s, then start playing from the head of the clip.
    await dragEdge(tester, rightEdge: true, fraction: -0.5);
    // Tap the video surface itself; the wrapper around it is wider than the
    // 9:16 frame, and its corners fall outside the clip.
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump();

    // Let fake playback run past the discarded tail; the ticker must keep
    // rewinding to the selection start instead of drifting to 3s.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(platform.positions[platform.createdCount]!, lessThan(const Duration(seconds: 2)));
  });

  testWidgets('result preview plays on loop once a render finishes', (tester) async {
    final output = File('${Directory.systemTemp.path}/done.mp4')..writeAsBytesSync([0]);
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
}
