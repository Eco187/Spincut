import 'dart:io';

import '../native/spin_native.dart';
import 'session.dart';

String deliveryStatusLabel(DeliveryResult result) => switch (result) {
  DeliveryResult.whatsAppOpened => 'WhatsApp opened — send not confirmed',
  DeliveryResult.chooserOpened => 'App chooser opened — send not confirmed',
  DeliveryResult.savedOnly => 'Saved to gallery',
  DeliveryResult.failed => 'Save failed',
};

String deliveryMessage(DeliveryResult result) => switch (result) {
  DeliveryResult.whatsAppOpened =>
    'Saved to your gallery. WhatsApp opened — confirm the send in the chat.',
  DeliveryResult.chooserOpened =>
    'Saved to your gallery. Choose an app and confirm the send.',
  DeliveryResult.savedOnly => 'Saved to DCIM/SpinCut in your gallery.',
  DeliveryResult.failed => 'Could not save this video on the device.',
};

/// Gets a rendered clip into the performer's hands, on their phone.
///
/// The booth loop is: publish to the gallery, then push it into WhatsApp
/// addressed to the number collected for that session. Publishing first is not
/// a nicety — WhatsApp can only read a shared content:// URI, never a path
/// inside SpinCut's private storage.
class VideoDelivery {
  const VideoDelivery();

  Future<DeliveryResult> deliver({
    required File video,
    String phone = '',
    String title = 'spincut',
    String caption = '',
  }) async {
    if (!await video.exists()) return DeliveryResult.failed;

    final uri = await SpinNative.saveVideoToGallery(video.path, title);
    if (uri == null) return DeliveryResult.failed;

    // Non-Android targets (and any build where WhatsApp refused) stop at the
    // saved file, which is still the useful half of the job.
    if (!SpinNative.supportsGallery ||
        phone.replaceAll(RegExp(r'[^0-9]'), '').isEmpty) {
      return DeliveryResult.savedOnly;
    }

    final direct = await SpinNative.sendViaWhatsApp(
      uri: uri,
      phone: phone,
      caption: caption,
    );
    return switch (direct) {
      true => DeliveryResult.whatsAppOpened,
      false => DeliveryResult.chooserOpened,
      null => DeliveryResult.savedOnly,
    };
  }

  /// Save with no share intent — used by the gallery screen.
  Future<bool> saveToGallery(File video, {String title = 'spincut'}) async =>
      await SpinNative.saveVideoToGallery(video.path, title) != null;
}
