import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/session/delivery_panel.dart';
import 'package:spincut/session/session.dart';
import 'package:spincut/session/video_delivery.dart';

class _FakeDelivery extends VideoDelivery {
  _FakeDelivery(this.result);

  final DeliveryResult result;
  String? title;
  String? phone;

  @override
  Future<DeliveryResult> deliver({
    required File video,
    String phone = '',
    String title = 'spincut',
    String caption = '',
  }) async {
    this.phone = phone;
    this.title = title;
    return result;
  }
}

void main() {
  testWidgets(
    'the panel reports a handoff honestly and never exports a phone',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final delivery = _FakeDelivery(DeliveryResult.whatsAppOpened);
      DeliveryResult? reported;
      final session = SpinSession(
        id: 'guest',
        createdAt: DateTime.utc(2026, 11, 28),
        phone: '+919876543210',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeliveryPanel(
              video: File('/tmp/spin.mp4'),
              session: session,
              delivery: delivery,
              onDelivered: (result) => reported = result,
            ),
          ),
        ),
      );

      expect(find.text('SAVE & OPEN WHATSAPP'), findsOneWidget);
      await tester.tap(find.text('SAVE & OPEN WHATSAPP'));
      await tester.pumpAndSettle();

      expect(reported, DeliveryResult.whatsAppOpened);
      expect(delivery.phone, session.phone);
      expect(delivery.title, isNot(contains('9876543210')));
      expect(find.textContaining('cannot confirm delivery'), findsOneWidget);
      expect(find.textContaining('confirm the send'), findsWidgets);
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
