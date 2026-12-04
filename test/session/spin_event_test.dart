import 'dart:io';

import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter_test/flutter_test.dart';
// The platform interface arrives transitively via path_provider, so it is not
// listed in pubspec; faking it is what keeps these writes off a real device.
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:spincut/capture/aspect_preset.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/edit_plan/motion_sequence.dart';
import 'package:spincut/edit_plan/style.dart';
import 'package:spincut/session/spin_event.dart';

void main() {
  SpinEvent planned({
    String id = '',
    String musicPath = '',
    int musicStartMs = 0,
    int musicEndMs = 0,
    String frameId = 'none',
    String aspectId = '9:16',
    int? targetSeconds,
    String motionEffectId = 'boomerang',
  }) => SpinEvent(
    id: id,
    name: 'Rahul\'s birthday',
    createdAt: DateTime.utc(2026, 11, 5),
    musicPath: musicPath,
    musicTrimStartMs: musicStartMs,
    musicTrimEndMs: musicEndMs,
    frameId: frameId,
    aspectId: aspectId,
    targetSeconds: targetSeconds,
    motionEffectId: motionEffectId,
  );

  group('what a clip inherits from the event', () {
    test('the song, border and shape travel on the capture setup', () {
      final event = planned(
        musicPath: '/data/Music/party.mp3',
        musicStartMs: 1000,
        musicEndMs: 24000,
        frameId: 'gold',
        aspectId: '1:1',
      );

      final setup = event.captureSetup;
      expect(setup.music!.sourcePath, '/data/Music/party.mp3');
      expect(setup.music!.trimStartMs, 1000);
      expect(setup.music!.trimEndMs, 24000);
      expect(setup.frame.id, 'gold');
      expect(setup.aspect.id, '1:1');
    });

    test('no song means no track, not an empty one', () {
      expect(planned().captureSetup.music, isNull);
      expect(planned().musicTrack, isNull);
    });

    test('an unprobed window opens at fifteen seconds, enough for a spin', () {
      // The renderer caps audio at the output duration anyway, but a zero-length
      // selection would fail validation and silently skip the music.
      final track = planned(musicPath: '/data/Music/new.mp3').musicTrack!;
      expect(track.trimStartMs, 0);
      expect(track.trimEndMs, 15000);
    });

    test('a chosen length is kept exactly', () {
      final track = planned(
        musicPath: '/data/Music/new.mp3',
        musicEndMs: 31000,
      ).musicTrack!;
      expect(track.trimEndMs, 31000);
    });

    test('unknown ids fall back rather than throwing mid-party', () {
      final event = planned(frameId: 'no-such-frame', aspectId: '7:3');
      expect(event.frame.id, FrameStyle.none.id);
      expect(event.aspect.id, AspectPreset.full.id);
    });

    test('the default motion effect seeds every new clip', () {
      final setup = planned(motionEffectId: 'hero').captureSetup;
      expect(setup.effects[EffectCategory.motion]!.id, 'hero');
    });

    test('an unknown effect id still yields a renderable spin', () {
      final setup = planned(motionEffectId: 'ghost').captureSetup;
      expect(setup.effectsOrDefault[EffectCategory.motion]!.id, kBoomerang.id);
    });

    test('sensor settings carry through so recording stays consistent', () {
      final event = planned(targetSeconds: 12)
          .copyWith(quality: ResolutionPreset.high, preferFrontCamera: false);
      final setup = event.captureSetup;
      expect(setup.quality, ResolutionPreset.high);
      expect(setup.preferFrontCamera, isFalse);
      expect(setup.targetSeconds, 12);
    });
  });

  group('copyWith', () {
    test('omitting the song keeps it', () {
      final event = planned(musicPath: '/data/Music/a.mp3');
      expect(event.copyWith(name: 'Renamed').musicPath, '/data/Music/a.mp3');
    });

    test('the sentinel drops it and null alone cannot', () {
      final event = planned(musicPath: '/data/Music/a.mp3');
      expect(event.copyWith(musicPath: clearField).hasMusic, isFalse);
      expect(event.copyWith(musicPath: null).hasMusic, isTrue);
    });

    test('manual length clears the auto-stop pick', () {
      final event = planned(targetSeconds: 6);
      expect(event.copyWith(targetSeconds: null).targetSeconds, 6);
      expect(event.copyWith(targetSeconds: clearField).targetSeconds, isNull);
    });
  });

  group('json round trip', () {
    test('survives a restart with the night still planned', () {
      final event = planned(
        musicPath: '/data/Music/party.mp3',
        musicEndMs: 24000,
        frameId: 'neon',
        aspectId: '4:5',
        targetSeconds: 12,
        motionEffectId: 'hero',
      ).copyWith(quality: ResolutionPreset.medium, preferFrontCamera: false);

      final restored = SpinEvent.fromJson(event.toJson());
      expect(restored, event);
      expect(restored.captureSetup, event.captureSetup);
    });

    test('reusable trims, fades and attribution survive a restart', () {
      const preset = MusicTrimPreset(
        id: 'chorus',
        label: 'Chorus',
        startMs: 5000,
        endMs: 15000,
        volume: 0.7,
        fadeInMs: 500,
        fadeOutMs: 1000,
      );
      final event =
          planned(
            musicPath: '/data/Music/party.mp3',
            musicStartMs: preset.startMs,
            musicEndMs: preset.endMs,
          ).copyWith(
            musicTrimPresets: const [preset],
            activeMusicTrimPresetId: preset.id,
            musicFadeInMs: preset.fadeInMs,
            musicFadeOutMs: preset.fadeOutMs,
            musicCredit: 'Artist · CC BY · Wikimedia Commons',
            musicLicense: 'CC BY',
            musicSourceUrl: 'https://commons.wikimedia.org/example',
            musicSourceLabel: 'Party instrumental',
          );

      final restored = SpinEvent.fromJson(event.toJson());
      expect(restored, event);
      expect(restored.musicTrimPresets.single, preset);
      expect(restored.musicTrack!.credit, event.musicCredit);
      expect(restored.musicTrack!.fadeInMs, 500);
      expect(restored.musicTrack!.fadeOutMs, 1000);
    });

    test('saved motion templates survive JSON and seed every guest', () {
      const template = MotionTemplate(
        id: 'motion_1',
        name: 'First Dance',
        option: EffectOption(
          id: 'motion_1',
          label: 'First Dance',
          category: EffectCategory.motion,
          passes: [EffectPass.forward, EffectPass.back],
        ),
      );
      final event = SpinEvent(
        name: 'Wedding',
        createdAt: DateTime(2026, 11, 28),
        motionEffectId: template.id,
        motionTemplates: const [template],
      );

      final restored = SpinEvent.fromJson(event.toJson());
      expect(restored, event);
      expect(restored.captureSetup.motionTemplates, [template]);
      expect(
        restored.captureSetup.effects[EffectCategory.motion],
        template.option,
      );
    });

    test('an event routine and its presets survive JSON and seed every guest', () {
      const preset = MotionPreset(
        id: 'seq_1',
        name: 'Midnight Drop',
        sequence: kPartySequence,
      );
      final event = SpinEvent(
        name: 'Wedding',
        createdAt: DateTime(2026, 11, 28),
        motionSequence: kPulseSequence,
        sequencePresets: const [preset],
      );

      final restored = SpinEvent.fromJson(event.toJson());
      expect(restored, event);
      expect(restored.motionSequence, kPulseSequence);
      expect(restored.sequencePresets, [preset]);
      // New clips inherit both the routine and the presets they can browse.
      expect(restored.captureSetup.sequence, kPulseSequence);
      expect(restored.captureSetup.sequencePresets, [preset]);
    });

    test('a corrupt routine preset is dropped, not fatal', () {
      final restored = SpinEvent.fromJson({
        'name': 'Wedding',
        'sequencePresets': [
          {'id': '', 'name': 'Broken', 'sequence': {}},
          {'id': 'seq_2', 'name': 'Good', 'sequence': kSmoothSequence.toJson()},
        ],
      });

      expect(restored.sequencePresets.single.id, 'seq_2');
      expect(restored.sequencePresets.single.name, 'Good');
    });

    test('copyWith clears the event routine only via the sentinel', () {
      final event = SpinEvent(
        name: 'Wedding',
        createdAt: DateTime(2026, 11, 28),
        motionSequence: kPartySequence,
      );

      expect(event.copyWith().motionSequence, kPartySequence);
      expect(event.copyWith(motionSequence: clearField).motionSequence, isNull);
    });

    test('a partial record reads as a sane default event', () {
      final restored = SpinEvent.fromJson({'name': 'Wedding'});
      expect(restored.name, 'Wedding');
      expect(restored.hasMusic, isFalse);
      expect(restored.frame.isNone, isTrue);
      expect(restored.aspect.id, AspectPreset.full.id);
      expect(restored.motionEffectId, kBoomerang.id);
    });
  });

  group('event persistence', () {
    late Directory storageRoot;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      storageRoot = await Directory.systemTemp.createTemp(
        'spincut-event-store',
      );
      PathProviderPlatform.instance = _FakePathProvider(storageRoot.path);
    });

    /// Saves are fire-and-forget so the sheet can close instantly; a test needs
    /// the write to have landed before it re-reads.
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    tearDown(() async {
      // Windows holds the JSON open briefly after a fire-and-forget write, so a
      // single zero-delay retry is not enough to make the folder deletable.
      for (var attempt = 0; attempt < 10; attempt++) {
        try {
          if (storageRoot.existsSync()) {
            storageRoot.deleteSync(recursive: true);
          }
          return;
        } on FileSystemException {
          await settle();
        }
      }
    });

    test('a planned night survives a restart', () async {
      final store = EventStore();
      await store.load();
      store.start(
        planned(
          musicPath: '/data/Music/party.mp3',
          musicStartMs: 1000,
          musicEndMs: 24000,
          frameId: 'gold',
          aspectId: '1:1',
          targetSeconds: 12,
        ),
      );
      await settle();

      // A fresh process knows nothing until it reads the file back.
      final reopened = EventStore();
      expect(reopened.hasEvent, isFalse);
      await reopened.load();
      expect(reopened.current, store.current);
      expect(reopened.draft, store.draft);
    });

    test('closing keeps the look as the next draft', () async {
      final store = EventStore();
      await store.load();
      final night = planned(musicPath: '/data/Music/a.mp3', frameId: 'neon');
      store.start(night);
      await settle();

      store.close();
      await settle();
      expect(store.hasEvent, isFalse);
      // The booth is idle but tonight's choices are not lost — a new event
      // starts from them instead of from blank defaults.
      expect(store.draft.musicPath, '/data/Music/a.mp3');
      expect(store.draft.frameId, 'neon');

      final reopened = EventStore();
      await reopened.load();
      expect(reopened.hasEvent, isFalse);
      expect(reopened.draft, night);
    });

    test(
      'closing archives the plan without deleting its reusable assets',
      () async {
        final store = EventStore();
        await store.load();
        final night = planned(
          id: 'event_a',
          musicPath: '/data/Music/a.mp3',
          frameId: 'neon',
        );
        store.start(night);
        await settle();

        store.close();
        await settle();

        expect(store.archive.single.event, night);
        expect(store.archive.single.closedAt, isA<DateTime>());
        final reopened = EventStore();
        await reopened.load();
        expect(reopened.archive.single.event, night);
        expect(reopened.hasEvent, isFalse);

        reopened.clearArchive();
        await settle();
        final cleared = EventStore();
        await cleared.load();
        expect(cleared.archive, isEmpty);
        expect(cleared.draft, night);
      },
    );

    test(
      'replacing an event archives it but editing the same event does not',
      () async {
        final store = EventStore();
        await store.load();
        store.start(planned(id: 'event_a', frameId: 'gold'));
        await settle();
        store.update((event) => event.copyWith(name: 'Edited'));
        await settle();
        expect(store.archive, isEmpty);

        store.start(planned(id: 'event_b', frameId: 'neon'));
        await settle();

        expect(store.archive.single.event.name, 'Edited');
        expect(store.current?.id, 'event_b');
      },
    );

    test('update rewrites the running event', () async {
      final store = EventStore();
      await store.load();
      store.start(planned(targetSeconds: 6));
      await settle();
      store.update((event) => event.copyWith(name: 'Anniversary'));
      await settle();

      final reopened = EventStore();
      await reopened.load();
      expect(reopened.current!.name, 'Anniversary');
      expect(reopened.current!.targetSeconds, 6);
    });

    test('a corrupt file does not stop the booth from opening', () async {
      final file = File(
        '${storageRoot.path}/external/SpinCut/spincut_event.json',
      );
      await file.create(recursive: true);
      await file.writeAsString('{not json');

      final store = EventStore();
      await store.load();
      expect(store.hasEvent, isFalse);
      expect(store.draft.name, isNotEmpty);
    });

    test('a missing file leaves no event and still offers a draft', () async {
      final store = EventStore();
      await store.load();
      expect(store.hasEvent, isFalse);
      expect(store.draft.hasMusic, isFalse);
    });
  });
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.temp);

  final String temp;

  @override
  Future<String?> getTemporaryPath() async => temp;

  @override
  Future<String?> getApplicationDocumentsPath() async => '$temp/documents';

  @override
  Future<String?> getExternalStoragePath() async => '$temp/external';

  @override
  Future<List<String>?> getExternalCachePaths() async => [];

  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => [];

  @override
  Future<String?> getApplicationSupportPath() async => '$temp/support';

  @override
  Future<String?> getLibraryPath() async => '$temp/library';
}
