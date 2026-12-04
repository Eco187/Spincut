import 'dart:io';

import 'package:flutter/material.dart';

import '../native/spin_native.dart';
import 'session.dart';
import 'video_delivery.dart';
import '../ui/theme/spin_theme.dart';

/// The end of the booth loop: hand this spin to the guest it belongs to.
///
/// One button does both halves in order, because they are not independent —
/// WhatsApp can only read the video once it has been published out of SpinCut's
/// private storage. Splitting them would let an operator share a file the
/// recipient cannot open.
class DeliveryPanel extends StatefulWidget {
  const DeliveryPanel({
    super.key,
    required this.video,
    required this.session,
    this.delivery = const VideoDelivery(),
    this.title = 'spincut',
    this.onDelivered,
  });

  final File video;
  final SpinSession? session;
  final VideoDelivery delivery;
  final String title;
  final ValueChanged<DeliveryResult>? onDelivered;

  @override
  State<DeliveryPanel> createState() => _DeliveryPanelState();
}

class _DeliveryPanelState extends State<DeliveryPanel> {
  bool _busy = false;
  DeliveryResult? _last;

  Future<void> _run() async {
    if (_busy) return;
    setState(() => _busy = true);
    final result = await widget.delivery.deliver(
      video: widget.video,
      phone: widget.session?.phone ?? '',
      title: 'spincut_${DateTime.now().millisecondsSinceEpoch}',
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _last = result;
    });
    widget.onDelivered?.call(result);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_message(result))));
  }

  static String _message(DeliveryResult result) => deliveryMessage(result);

  @override
  Widget build(BuildContext context) {
    final phone = widget.session?.phone ?? '';
    final missingPhone = phone.isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.chat_bubble_outline,
                size: 15,
                color: missingPhone ? Colors.white38 : SpinColors.lime,
              ),
              const SizedBox(width: 6),
              Text(
                missingPhone ? 'NO NUMBER ON THIS SESSION' : 'SEND TO $phone',
                style: const TextStyle(fontSize: 11, letterSpacing: 1),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _run,
            icon: _busy
                ? const SizedBox(
                    height: 16,
                    width: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_outlined),
            label: Text(
              missingPhone ? 'SAVE TO GALLERY' : 'SAVE & OPEN WHATSAPP',
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: missingPhone
                  ? SpinColors.surfaceAlt
                  : SpinColors.lime,
              foregroundColor: missingPhone ? Colors.white : SpinColors.ink,
              textStyle: const TextStyle(
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'SpinCut opens the handoff; it cannot confirm delivery.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: Colors.white30),
          ),
          if (_last != null && SpinNative.supportsGallery) ...[
            const SizedBox(height: 6),
            Text(
              _message(_last!),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ],
        ],
      ),
    );
  }
}
