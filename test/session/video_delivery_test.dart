import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/session/session.dart';
import 'package:spincut/session/video_delivery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.spincut.app/native');
  late Directory root;
  late File video;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    root = await Directory.systemTemp.createTemp('spincut-delivery');
    video = File('${root.path}/spin.mp4')..writeAsBytesSync([1, 2, 3]);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('WhatsApp opening is a handoff, not a confirmed send', () async {
    String? title;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'saveVideoToGallery') {
            title = call.arguments['title'] as String;
            return 'content://media/external/video/media/1';
          }
          if (call.method == 'sendViaWhatsApp') return true;
          throw StateError('Unexpected call ${call.method}');
        });

    final result = await const VideoDelivery().deliver(
      video: video,
      phone: '+919876543210',
      title: 'spincut_123',
    );

    expect(result, DeliveryResult.whatsAppOpened);
    expect(title, 'spincut_123');
    expect(deliveryStatusLabel(result), contains('send not confirmed'));
    expect(deliveryMessage(result), contains('confirm the send'));
  });

  test('a chooser handoff is reported separately', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'saveVideoToGallery') {
            return 'content://media/external/video/media/1';
          }
          if (call.method == 'sendViaWhatsApp') return false;
          throw StateError('Unexpected call ${call.method}');
        });

    final result = await const VideoDelivery().deliver(
      video: video,
      phone: '9876543210',
    );

    expect(result, DeliveryResult.chooserOpened);
  });

  test('a saved gallery copy does not claim a handoff', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'saveVideoToGallery') {
            return 'content://media/external/video/media/1';
          }
          throw StateError('No phone means no WhatsApp call');
        });

    final result = await const VideoDelivery().deliver(video: video);

    expect(result, DeliveryResult.savedOnly);
  });

  test('a failed gallery publish is reported as failed', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);

    final result = await const VideoDelivery().deliver(
      video: video,
      phone: '9876543210',
    );

    expect(result, DeliveryResult.failed);
  });
}
