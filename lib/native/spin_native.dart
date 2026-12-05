import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../session/session.dart';

/// Dart side of SpinCut's own platform channel.
///
/// A mock-grade bridge, deliberately: phone-number autofill, "save to gallery"
/// and the WhatsApp hand-off are one MethodChannel call each against the
/// Activity, so there is no third-party plugin to resolve or pin. Every method
/// answers null-safe on non-Android targets, so tests and desktop builds can
/// drive the same code path.
class SpinNative {
  const SpinNative._();

  static const MethodChannel _channel = MethodChannel('com.spincut.app/native');

  /// The device's own number, read from the telephony subscription.
  ///
  /// Returns null when the platform cannot answer (no SIM, tablet, iOS, desk
  /// top) or when the OS denies it — `line1Number` is empty on most modern
  /// Android builds without carrier privileges. Callers must offer manual entry.
  static Future<String?> phoneNumber() async {
    try {
      final value = await _channel.invokeMethod<String>('getPhoneNumber');
      if (value == null || value.trim().isEmpty) return null;
      return value.trim();
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Requests READ_PHONE_STATE first, then reads the number.
  ///
  /// Throws [PlatformException] if the user denies the permission, which is how
  /// the UI decides to fall back to the keyboard.
  static Future<String?> requestPhoneNumber() async {
    try {
      final value = await _channel.invokeMethod<String>('requestPhoneNumber');
      if (value == null || value.trim().isEmpty) return null;
      return value.trim();
    } on MissingPluginException {
      return null;
    }
  }

  /// Copies [filePath] into the device gallery under `DCIM/SpinCut`.
  ///
  /// Returns the gallery URI, or null when the file could not be published.
  static Future<String?> saveVideoToGallery(
    String filePath,
    String title,
  ) async {
    try {
      return await _channel.invokeMethod<String>('saveVideoToGallery', {
        'path': filePath,
        'title': title,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Whether this build can actually publish to a gallery (Android only).
  static bool get supportsGallery =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Keeps the display awake while a long render runs, or releases it.
  ///
  /// A render can outlast the screen timeout, and a sleeping display throttles
  /// the CPU and can suspend the process mid-encode. No-op on platforms without
  /// the hook, so tests and desktop builds drive the same code path.
  static Future<void> setKeepScreenOn(bool on) async {
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {'on': on});
    } on PlatformException {
      // The host does not implement the hook; rendering still works.
    } on MissingPluginException {
      // Tests and desktop builds.
    }
  }

  /// Opens WhatsApp with the video at [uri] addressed to [phone].
  ///
  /// Returns true after WhatsApp opens, false after the system chooser opens,
  /// and null when neither handoff opens. Neither value confirms a send.
  /// [uri] must be a content:// URI from [saveVideoToGallery]; a file path would
  /// be rejected as an exposed file URI.
  static Future<bool?> sendViaWhatsApp({
    required String uri,
    required String phone,
    String caption = '',
  }) async {
    try {
      return await _channel.invokeMethod<bool>('sendViaWhatsApp', {
        'uri': uri,
        'phone': phone,
        'caption': caption,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Digits only (a leading `+` is kept); everything else is formatting noise.
  static String normalizeForStorage(String raw) =>
      SessionStore.normalizePhone(raw);
}
