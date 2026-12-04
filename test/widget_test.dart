import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/clip_metadata.dart';
import 'package:spincut/main.dart';
import 'package:spincut/session/session.dart';
import 'package:spincut/session/spin_event.dart';
import 'package:spincut/storage/video_import.dart';

base class _ImportVideo extends PlatformFile {
  _ImportVideo({required this.name, required this.path, required this.size});

  @override
  final String name;
  @override
  final String path;
  final int size;

  @override
  Uri get uri => Uri.file(path);

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => size;

  @override
  Future<int?> length() async => size;

  @override
  Future<Uint8List> readAsBytes() => File(path).readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() =>
      File(path).openRead().map(Uint8List.fromList);
}

base class _ReadyImport extends VideoImportService {
  _ReadyImport({required this.picked, required this.output}) : super();

  final PlatformFile picked;
  final String output;
  int copyCalls = 0;

  @override
  Future<PlatformFile?> pickFile() async => picked;

  @override
  Future<String> copy(PlatformFile file) async {
    copyCalls++;
    return output;
  }
}

base class _FailingImport extends VideoImportService {
  _FailingImport(this.picked) : super();

  final PlatformFile picked;

  @override
  Future<PlatformFile?> pickFile() async => picked;

  @override
  Future<String> copy(PlatformFile file) async =>
      throw const VideoImportException('Unreadable video');
}

void main() {
  testWidgets('home screen offers a new guest and states the promise', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SpinCutApp());

    expect(find.text('SPINCUT'), findsOneWidget);
    expect(find.textContaining('MAKE EVERY SPIN'), findsOneWidget);
    expect(find.text('NEW GUEST'), findsOneWidget);
  });

  testWidgets('gallery opens instead of promising a future feature', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SpinCutApp());

    await tester.tap(find.byIcon(Icons.video_library_outlined));
    await tester.pumpAndSettle();

    expect(find.text('GALLERY'), findsOneWidget);
    expect(find.textContaining('No spins yet'), findsOneWidget);
    // The old placeholder must not survive the real screen.
    expect(find.text('Your local gallery is coming soon.'), findsNothing);
  });

  testWidgets('new guest flow plans the event before asking for a number', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SpinCutApp());

    await tester.tap(find.text('NEW GUEST'));
    await tester.pumpAndSettle();

    // Nothing is recorded raw any more: music, frame and shape are settled for
    // the night first, so they cannot be asked again between guests.
    expect(find.text('EVENT SETUP'), findsOneWidget);
    expect(find.text('WHO IS THIS SPIN FOR?'), findsNothing);
  });

  testWidgets('event setup collects the night-wide look in one place', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SpinCutApp());

    await tester.tap(find.text('NEW EVENT'));
    await tester.pumpAndSettle();

    for (final heading in [
      'EVENT SETUP',
      'MUSIC',
      'FRAME',
      'SHAPE',
      'LENGTH',
      'CAMERA',
      'DEFAULT SPIN',
    ]) {
      expect(find.text(heading), findsOneWidget, reason: '$heading missing');
    }
    expect(find.text('SEARCH MUSIC'), findsOneWidget);
    expect(find.text('FILES'), findsOneWidget);
    expect(find.text('START EVENT'), findsOneWidget);
  });

  testWidgets('the home screen shows what tonight clips will inherit', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SpinCutApp());

    // Nothing planned yet, so the chip says so rather than hiding the state.
    expect(find.textContaining('No event planned'), findsOneWidget);
  });

  testWidgets('video import attaches once and opens the chosen guest editor', (
    WidgetTester tester,
  ) async {
    const output = '/app/SpinCut/Clips/take.mp4';
    final imports = _ReadyImport(
      picked: _ImportVideo(
        name: 'take.mp4',
        path: '/downloads/take.mp4',
        size: 4,
      ),
      output: output,
    );
    final events = EventStore()
      ..start(SpinEvent(name: 'Party', createdAt: DateTime(2026, 11, 28)));
    final sessions = SessionStore();
    String? editedPath;
    String? editedSession;

    await tester.pumpWidget(
      MaterialApp(
        home: SpinCutHomeScreen(
          events: events,
          sessions: sessions,
          videoImports: imports,
          probeVideo: (_) async => const ClipMetadata(
            durationMs: 1000,
            fps: 30,
            width: 720,
            height: 1280,
          ),
          openEditor:
              (_, {required clipPath, required setup, store, sessionId}) async {
                editedPath = clipPath;
                editedSession = sessionId;
                return null;
              },
        ),
      ),
    );

    await tester.tap(find.text('IMPORT VIDEO'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'WhatsApp number'),
      '9876543210',
    );
    await tester.tap(find.text('START SESSION'));
    await tester.pumpAndSettle();

    expect(imports.copyCalls, 1);
    expect(editedPath, output);
    expect(sessions.recentFirst.single.clipPaths, [output]);
    expect(editedSession, sessions.recentFirst.single.id);
  });

  testWidgets('a failed import leaves no clip attached to the guest', (
    WidgetTester tester,
  ) async {
    final imports = _FailingImport(
      _ImportVideo(name: 'take.mp4', path: '/downloads/take.mp4', size: 4),
    );
    final events = EventStore()
      ..start(SpinEvent(name: 'Party', createdAt: DateTime(2026, 11, 28)));
    final sessions = SessionStore();

    await tester.pumpWidget(
      MaterialApp(
        home: SpinCutHomeScreen(
          events: events,
          sessions: sessions,
          videoImports: imports,
        ),
      ),
    );

    await tester.tap(find.text('IMPORT VIDEO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('START SESSION'));
    await tester.pumpAndSettle();

    expect(sessions.recentFirst.single.clipPaths, isEmpty);
    expect(find.textContaining('Could not import video'), findsOneWidget);
  });
}
