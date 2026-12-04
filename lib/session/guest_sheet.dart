import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../native/spin_native.dart';
import 'session.dart';
import '../ui/theme/spin_theme.dart';

/// Asks who this spin belongs to, before the camera opens.
///
/// The number is the delivery address: a performer steps off the 360 rig and
/// their video lands in their WhatsApp seconds later. It stays its own sheet
/// because it is per-guest while the rig settings are per-event.
Future<SpinSession?> openGuestSheet(
  BuildContext context,
  SessionStore store, {
  SpinSession? existing,
}) => showModalBottomSheet<SpinSession>(
  context: context,
  isScrollControlled: true,
  backgroundColor: SpinColors.ink,
  builder: (_) => _GuestSheet(store: store, existing: existing),
);

class _GuestSheet extends StatefulWidget {
  const _GuestSheet({required this.store, this.existing});

  final SessionStore store;
  final SpinSession? existing;

  @override
  State<_GuestSheet> createState() => _GuestSheetState();
}

class _GuestSheetState extends State<_GuestSheet> {
  late final TextEditingController _phone = TextEditingController(
    text: widget.existing?.phone ?? '',
  );
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  bool _readingNumber = false;
  String? _hint;

  @override
  void dispose() {
    _phone.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _autofill() async {
    setState(() => _readingNumber = true);
    String? number;
    try {
      number = await SpinNative.requestPhoneNumber();
    } on PlatformException {
      number = null;
    }
    if (!mounted) return;
    setState(() {
      _readingNumber = false;
      _hint = number == null
          ? 'This device gave no number. Type the guest number instead.'
          : 'Filled from this SIM. Replace it if the video goes elsewhere.';
      if (number != null && _phone.text.trim().isEmpty) {
        _phone.text = SpinNative.normalizeForStorage(number);
      }
    });
  }

  void _save() {
    final phone = SpinNative.normalizeForStorage(_phone.text);
    if (phone.isNotEmpty && !SessionStore.isValidPhone(phone)) {
      setState(() => _hint = 'That number looks too short to reach WhatsApp.');
      return;
    }
    final name = _name.text.trim();
    final existing = widget.existing;
    if (existing != null) {
      Navigator.of(context).pop(
        widget.store.update(
          existing.id,
          (s) => s.copyWith(phone: phone, name: name),
        ),
      );
      return;
    }
    // Reuse the newest session carrying this exact number, so re-recording the
    // same guest does not open a duplicate thread.
    final match = phone.isEmpty
        ? null
        : widget.store.recentFirst.where((s) => s.phone == phone).firstOrNull;
    if (match != null) {
      widget.store.setActive(match.id);
      Navigator.of(context).pop(
        widget.store.update(match.id, (s) => s.copyWith(name: name)) ?? match,
      );
      return;
    }
    Navigator.of(context).pop(widget.store.start(phone: phone, name: name));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'WHO IS THIS SPIN FOR?',
              style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.4),
            ),
            const SizedBox(height: 4),
            const Text(
              'The number is where the finished video goes.',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.telephoneNumber],
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s-]')),
              ],
              decoration: const InputDecoration(
                labelText: 'WhatsApp number',
                hintText: '+91 98765 43210',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name (optional)'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _readingNumber ? null : _autofill,
                  icon: _readingNumber
                      ? const SizedBox(
                          height: 14,
                          width: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sim_card_outlined, size: 18),
                  label: const Text('USE DEVICE NUMBER'),
                ),
                const Spacer(),
                if (widget.existing != null)
                  TextButton(
                    onPressed: () =>
                        Navigator.of(context).maybePop(widget.existing),
                    child: const Text('KEEP AS IS'),
                  ),
              ],
            ),
            if (_hint != null) ...[
              const SizedBox(height: 6),
              Text(
                _hint!,
                style: const TextStyle(fontSize: 11, color: Colors.white38),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check_rounded),
              label: const Text('START SESSION'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                backgroundColor: SpinColors.lime,
                foregroundColor: SpinColors.ink,
                textStyle: const TextStyle(
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
