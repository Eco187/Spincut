import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:spincut/session/event_operations_screen.dart';
import 'package:spincut/session/session.dart';
import 'package:spincut/session/spin_event.dart';

void main() {
  late Directory root;
  late EventStore events;
  late SessionStore sessions;

  SpinEvent event(String id, {String frameId = 'none'}) => SpinEvent(
    id: id,
    name: 'Event $id',
    createdAt: DateTime.utc(2026, 11, 28),
    frameId: frameId,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('spincut-operations');
    PathProviderPlatform.instance = _FakePathProvider();
    events = EventStore();
    sessions = SessionStore();
    await events.load();
    await sessions.load();
  });

  tearDown(() async {
    for (var attempt = 0; attempt < 10; attempt++) {
      try {
        if (root.existsSync()) root.deleteSync(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(Duration.zero);
      }
    }
  });

  Future<void> open(
    WidgetTester tester, {
    Future<void> Function()? purge,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: EventOperationsScreen(
          events: events,
          sessions: sessions,
          storageSize: () async => 0,
          purgeGuestMedia: purge ?? () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester, String action) async {
    final target = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(action),
    );
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('closing archives an event and archive reuse starts a new one', (
    tester,
  ) async {
    events.start(event('a'));
    await open(tester);

    expect(find.text('Event a'), findsOneWidget);
    expect(find.text('LOCAL ACTIVITY'), findsOneWidget);
    await tap(tester, 'CLOSE EVENT');
    await confirm(tester, 'CLOSE EVENT');

    expect(events.hasEvent, isFalse);
    expect(events.archive.single.event.id, 'a');
    expect(find.text('NO ACTIVE EVENT'), findsOneWidget);

    await tap(tester, 'REUSE');
    expect(events.hasEvent, isTrue);
    expect(events.current?.id, isNot('a'));
    expect(find.text('Event a'), findsNWidgets(2));
  });

  testWidgets('guest purge requires confirmation and clears records', (
    tester,
  ) async {
    var purges = 0;
    final guest = sessions.start(phone: '+919876543210', name: 'Asha');
    sessions.addRender(guest.id, '/tmp/spin.mp4');
    sessions.recordDelivery(
      guest.id,
      '/tmp/spin.mp4',
      DeliveryResult.whatsAppOpened,
    );
    await open(tester, purge: () async => purges++);

    await tap(tester, 'DELETE GUEST DATA & MEDIA');
    expect(purges, 0);
    expect(sessions.sessions, hasLength(1));
    await confirm(tester, 'CANCEL');
    expect(sessions.sessions, hasLength(1));

    await tap(tester, 'DELETE GUEST DATA & MEDIA');
    await confirm(tester, 'DELETE EVERYTHING');

    expect(purges, 1);
    expect(sessions.sessions, isEmpty);
    expect(find.text('Guest data and private media deleted.'), findsOneWidget);
  });
}

class _FakePathProvider extends PathProviderPlatform {
  @override
  Future<String?> getTemporaryPath() async => null;

  @override
  Future<String?> getApplicationDocumentsPath() async => null;

  @override
  Future<String?> getExternalStoragePath() async => null;

  @override
  Future<List<String>?> getExternalCachePaths() async => [];

  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => [];

  @override
  Future<String?> getApplicationSupportPath() async => null;

  @override
  Future<String?> getLibraryPath() async => null;
}
