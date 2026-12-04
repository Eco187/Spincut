import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/session/event_screen.dart';
import 'package:spincut/session/spin_event.dart';

/// A song handed back by the fake picker. The real one is the plugin's
/// `PlatformFile`, which tests cannot construct usefully.
class _FakeAudio implements AudiableFile {
  _FakeAudio(this.name);

  @override
  final String name;

  @override
  Future<List<int>> readAsBytes() async => List.filled(16, 7);
}

void main() {
  late Directory root;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    root = await Directory.systemTemp.createTemp('spincut-event-sheet');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  SpinEvent blank() =>
      SpinEvent(name: 'Diwali', createdAt: DateTime.utc(2026, 11, 5));

  /// Where the sheet copies a picked song. Injected rather than resolved from
  /// storage: path_provider's channel answers asynchronously, so the app's own
  /// sync lookup cannot see a fake provider, and an unseeded import would write
  /// into real temp files the test could not clean up.
  Future<String> musicDir() async =>
      '${root.path}${Platform.pathSeparator}Music';

  /// Opens the sheet over [initial], picks a song when [pickAudio] is given,
  /// runs [interact] against the remaining controls, then presses START EVENT
  /// and returns whatever the sheet committed.
  Future<SpinEvent?> plan(
    WidgetTester tester,
    SpinEvent initial, {
    Future<AudiableFile?> Function()? pickAudio,
    int songMs = 0,
    Future<void> Function(_Sheet)? interact,
  }) async {
    SpinEvent? committed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                committed = await openEventSetup(
                  context,
                  initial,
                  pickAudio: pickAudio ?? (() async => null),
                  musicProbe: (_) async => songMs,
                  musicDir: musicDir,
                );
              },
              child: const Text('OPEN'),
            ),
          ),
        ),
      ),
    );

    final sheet = _Sheet(tester);
    await sheet.tapText('OPEN');
    if (pickAudio != null) await sheet.tapText('FILES');

    if (interact != null) await interact(sheet);

    await sheet.tapText('START EVENT');
    return committed;
  }

  testWidgets('a planned song is copied in and its whole length selected', (
    WidgetTester tester,
  ) async {
    final event = await plan(
      tester,
      blank(),
      pickAudio: () async => _FakeAudio('aaj.mp3'),
      songMs: 21000,
    );

    expect(event, isNotNull);
    expect(event!.musicPath, endsWith('aaj.mp3'));
    // Imported, not referenced: moving the original in Downloads must not be
    // able to break the rest of the night.
    expect(File(event.musicPath).existsSync(), isTrue);
    expect(event.musicTrimStartMs, 0);
    expect(event.musicTrimEndMs, 21000);
    expect(event.captureSetup.music!.trimEndMs, 21000);
  });

  testWidgets('an unprobed song still commits a usable window', (
    WidgetTester tester,
  ) async {
    final event = await plan(
      tester,
      blank(),
      pickAudio: () async => _FakeAudio('unknown.mp3'),
    );

    expect(event!.hasMusic, isTrue);
    expect(event.musicTrimEndMs, 15000);
  });

  testWidgets('a second pick does not overwrite the first song', (
    WidgetTester tester,
  ) async {
    var picks = 0;
    final event = await plan(
      tester,
      blank(),
      pickAudio: () async {
        picks++;
        // Same name both times — the sheet has to disambiguate by itself.
        return _FakeAudio('same.mp3');
      },
      songMs: 9000,
      interact: (sheet) async {
        // Clearing then re-picking is what a user does when the first file was
        // the wrong take; the copy already made must stay on disk.
        await sheet.tapIcon(Icons.close_rounded);
        await sheet.tapText('FILES');
      },
    );

    expect(picks, 2);
    expect(event!.musicPath, endsWith('same (2).mp3'));
    // The first copy survives untouched, so an earlier guest's clip still resolves.
    expect(
      Directory('${root.path}${Platform.pathSeparator}Music').listSync(),
      hasLength(2),
    );
  });

  testWidgets('named trims can be updated, reapplied and deleted', (
    WidgetTester tester,
  ) async {
    final event = await plan(
      tester,
      blank(),
      pickAudio: () async => _FakeAudio('set.mp3'),
      songMs: 30000,
      interact: (sheet) async {
        await sheet.tapText('SAVE TRIM');
        await sheet.enterDialogText('Hook');
        await sheet.tapText('Save');
        await sheet.setSlider('start 0:00', 0.2);
        await sheet.tapText('UPDATE TRIM');
        await sheet.enterDialogText('Hook edit');
        await sheet.tapText('Save');
        await sheet.setSlider('start 0:06', 0.4);
        await sheet.tapText('NEW TRIM');
        await sheet.enterDialogText('Verse');
        await sheet.tapText('Save');
        await sheet.tapText('Hook edit');
        await sheet.deleteTrim('Hook edit');
      },
    );

    expect(event!.musicTrimPresets.map((preset) => preset.label), ['Verse']);
    expect(event.activeMusicTrimPresetId, isEmpty);
    expect(event.musicTrimStartMs, 6000);
  });

  testWidgets('shape, length and lens are set once for every guest', (
    WidgetTester tester,
  ) async {
    final event = await plan(
      tester,
      blank(),
      interact: (sheet) async {
        await sheet.tapText('1:1');
        await sheet.tapText('12s');
        await sheet.tapText('BACK');
      },
    );

    expect(event!.aspect.id, '1:1');
    expect(event.targetSeconds, 12);
    expect(event.preferFrontCamera, isFalse);
    // What the recorder and editor actually receive.
    expect(event.captureSetup.aspect.id, '1:1');
    expect(event.captureSetup.targetSeconds, 12);
    expect(event.captureSetup.preferFrontCamera, isFalse);
    expect(
      event.captureSetup.effects[EffectCategory.motion]!.id,
      kBoomerang.id,
    );
  });

  testWidgets('named motions can be saved, reapplied, updated and deleted', (
    WidgetTester tester,
  ) async {
    final event = await plan(
      tester,
      blank(),
      interact: (sheet) async {
        await sheet.tapText('HERO FS FX FS');
        await sheet.tapText('SAVE MOTION');
        await sheet.enterDialogText('First Dance');
        await sheet.tapText('Save');
        await sheet.tapText('BOOMERANG F R');
        await sheet.tapText('FIRST DANCE FS FX FS');
        await sheet.tapText('UPDATE MOTION');
        await sheet.enterDialogText('First Dance Edit');
        await sheet.tapText('Save');
        await sheet.tapIcon(Icons.delete_outline);
      },
    );

    expect(event!.motionTemplates, isEmpty);
    expect(event.motionEffectId, kBoomerang.id);
    expect(
      event.captureSetup.effects[EffectCategory.motion]!.id,
      kBoomerang.id,
    );
  });

  testWidgets('a look preset fills the frame, shape and length in one tap', (
    WidgetTester tester,
  ) async {
    final event = await plan(
      tester,
      SpinEvent(name: '', createdAt: DateTime.utc(2026, 11, 5)),
      interact: (sheet) => sheet.tapText('Birthday'),
    );

    expect(event!.name, 'Birthday');
    expect(event.frameId, 'gold');
    expect(event.aspect.id, '9:16');
    expect(event.targetSeconds, 12);
  });

  testWidgets('the name typed in the sheet is the name saved', (
    WidgetTester tester,
  ) async {
    final event = await plan(
      tester,
      blank(),
      interact: (sheet) => sheet.enterText('Sunita\'s wedding'),
    );

    expect(event!.name, 'Sunita\'s wedding');
  });

  testWidgets(
    'backing out without touching anything keeps the inherited look',
    (WidgetTester tester) async {
      final initial = SpinEvent(
        name: 'Sangeet',
        createdAt: DateTime.utc(2026, 11, 5),
        frameId: 'gold',
        aspectId: '4:5',
      );
      final event = await plan(tester, initial);

      // START EVENT on an untouched draft commits what was already planned, so
      // re-opening the sheet mid-night cannot silently reset tonight's look.
      expect(event!.frameId, 'gold');
      expect(event.aspect.id, '4:5');
      expect(event.hasMusic, isFalse);
    },
  );
}

/// Drives the sheet past its own height. The plan is taller than the 800px test
/// surface, so a control below the fold reports itself found but hits nothing;
/// scrolling it into the sheet's list view is what makes a tap land.
class _Sheet {
  _Sheet(this._tester);

  final WidgetTester _tester;

  /// The sheet's own scroll view, once it exists. Controls below its fold are
  /// reported as found but hit nothing until scrolled in, so every interaction
  /// reaches for this — and a tap before the sheet opens has no scroller at all.
  /// No `.first`: that throws on an empty match instead of reporting one.
  Finder get _scroller => find.descendant(
    of: find.byType(BottomSheet),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );

  /// Short frames, not `pumpAndSettle`: an import chains the picker, the file
  /// write and the probe across separate microtasks, and each pumped frame only
  /// drains one of them. A long duration advances the clock without adding
  /// turns, which leaves that chain half-run.
  Future<void> settle([int rounds = 10]) async {
    for (var i = 0; i < rounds; i++) {
      await _tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> _reveal(Finder target) async {
    if (_scroller.evaluate().isEmpty) return;
    await _tester.dragUntilVisible(target, _scroller, const Offset(0, -80));
  }

  Future<void> tapText(String text) async {
    final target = find.text(text);
    await _reveal(target);
    await _tester.tap(target);
    await settle();
  }

  Future<void> tapIcon(IconData icon) async {
    final target = find.byIcon(icon);
    await _reveal(target);
    await _tester.tap(target);
    await settle();
  }

  Future<void> deleteTrim(String label) async {
    final chip = find.ancestor(
      of: find.text(label),
      matching: find.byType(InputChip),
    );
    _tester.widget<InputChip>(chip).onDeleted!();
    await settle();
  }

  Future<void> enterDialogText(String value) async {
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await _tester.enterText(field, value);
    await settle();
  }

  Future<void> setSlider(String label, double value) async {
    final row = find.ancestor(of: find.text(label), matching: find.byType(Row));
    final slider = find.descendant(of: row, matching: find.byType(Slider));
    await _reveal(slider);
    _tester.widget<Slider>(slider).onChanged!(value);
    await settle();
  }

  Future<void> enterText(String value) async {
    final target = find.byType(TextField);
    await _reveal(target);
    await _tester.enterText(target, value);
    await settle();
  }
}
