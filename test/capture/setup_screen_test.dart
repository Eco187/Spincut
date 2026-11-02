import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/capture/aspect_preset.dart';
import 'package:spincut/capture/capture_setup.dart';
import 'package:spincut/capture/setup_screen.dart';
import 'package:spincut/edit_plan/effects.dart';

/// Captures what the sheet pops, since the host's await resumes after the
/// animation finishes rather than inside the tap.
CaptureSetup? _hostResult;

void main() {
  setUp(() => _hostResult = null);

  Future<void> pumpSheet(WidgetTester tester, CaptureSetup initial) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => _hostResult = await openSetup(context, initial),
              child: const Text('OPEN'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();
  }

  testWidgets('the sheet shows every pre-record decision', (tester) async {
    await pumpSheet(tester, const CaptureSetup());

    expect(find.text('CAMERA'), findsOneWidget);
    expect(find.text('SHAPE'), findsOneWidget);
    expect(find.text('LENGTH'), findsOneWidget);
    expect(find.text('EFFECTS'), findsOneWidget);
    expect(find.text('FHD'), findsOneWidget);
    expect(find.text('FRONT'), findsOneWidget);
    expect(find.text('9:16'), findsOneWidget);
    expect(find.text('15s'), findsOneWidget);
    expect(find.text('OPEN CAMERA'), findsOneWidget);
  });

  testWidgets('changes are returned together when the camera opens', (tester) async {
    await pumpSheet(tester, const CaptureSetup());

    for (final label in ['4:5', 'BACK', '12s', 'HERO FS FX FS']) {
      await tester.ensureVisible(find.text(label).first);
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('OPEN CAMERA'));
    await tester.pumpAndSettle();

    final setup = _hostResult;
    expect(setup, isNotNull);
    expect(setup!.aspect.label, '4:5');
    expect(setup.preferFrontCamera, isFalse);
    expect(setup.targetSeconds, 12);
    expect(setup.effects[EffectCategory.motion]?.id, 'hero');
    expect(setup.effects.passes.length, 3);
  });

  testWidgets('backing out dismisses without a result', (tester) async {
    await pumpSheet(tester, const CaptureSetup());

    // Dragging the sheet down closes it without popping a value.
    await tester.drag(find.text('SET UP YOUR SPIN'), const Offset(0, 800));
    await tester.pumpAndSettle();

    expect(find.text('SET UP YOUR SPIN'), findsNothing);
    expect(_hostResult, isNull);
  });

  group('CaptureSetup', () {
    test('defaults to a selfie FHD boomerang in 9:16', () {
      const setup = CaptureSetup();
      expect(setup.quality, ResolutionPreset.veryHigh);
      expect(setup.preferFrontCamera, isTrue);
      expect(setup.aspect, AspectPreset.full);
      expect(setup.effects[EffectCategory.motion]?.id, 'boomerang');
      expect(setup.targetSeconds, isNull);
    });

    test('copyWith clears the length target only when asked', () {
      const setup = CaptureSetup(targetSeconds: 6);
      expect(setup.copyWith(quality: ResolutionPreset.high).targetSeconds, 6);
      expect(setup.copyWith(targetSeconds: null).targetSeconds, isNull);
    });

    test('an empty effect selection still yields a renderable motion pick', () {
      const bare = CaptureSetup(effects: EffectSelection.none);
      expect(bare.effectsOrDefault[EffectCategory.motion]?.id, 'boomerang');
    });
  });
}
