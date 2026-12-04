import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/session/session.dart';
import 'package:spincut/session/session_gallery_screen.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../ui/fake_video_player_platform.dart';

void main() {
  late FakeVideoPlayerPlatform platform;

  setUp(() {
    platform = FakeVideoPlayerPlatform()
      ..initializedEvent = VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 2),
        size: const Size(1080, 1920),
      );
    VideoPlayerPlatform.instance = platform;
  });

  testWidgets('gallery plays a finished spin from its thumbnail row', (
    tester,
  ) async {
    final video = File('${Directory.systemTemp.path}/gallery-play.mp4')
      ..writeAsBytesSync([0]);
    final store = SessionStore();
    final session = store.start(name: 'Asha');
    store.addRender(session.id, video.path);

    await tester.pumpWidget(
      MaterialApp(home: SessionGalleryScreen(store: store)),
    );
    await tester.pump();
    await tester.tap(find.text('gallery-play.mp4'));
    await tester.pumpAndSettle();

    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.text('gallery-play.mp4'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  testWidgets('gallery deletion requires confirmation and removes the render', (
    tester,
  ) async {
    final video = File('${Directory.systemTemp.path}/gallery-delete.mp4')
      ..writeAsBytesSync([0]);
    final store = SessionStore();
    final session = store.start(name: 'Asha');
    store.addRender(session.id, video.path);

    await tester.pumpWidget(
      MaterialApp(home: SessionGalleryScreen(store: store)),
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE VIDEO'));
    await tester.pumpAndSettle();

    expect(find.text('DELETE VIDEO?'), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(video.existsSync(), isTrue);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE VIDEO'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'DELETE'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(video.existsSync(), isFalse);
    expect(store.sessions.single.renderPaths, isEmpty);
  });
}
