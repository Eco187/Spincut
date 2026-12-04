import 'dart:async';

import 'package:flutter/material.dart';

import '../storage/clip_storage.dart';
import 'event_screen.dart';
import 'session.dart';
import 'session_gallery_screen.dart' show formatBytes;
import 'spin_event.dart';
import '../ui/theme/spin_theme.dart';

Future<void> openEventOperations(
  BuildContext context, {
  required EventStore events,
  required SessionStore sessions,
}) => Navigator.of(context).push(
  MaterialPageRoute(
    builder: (_) => EventOperationsScreen(events: events, sessions: sessions),
  ),
);

class EventOperationsScreen extends StatefulWidget {
  const EventOperationsScreen({
    super.key,
    required this.events,
    required this.sessions,
    this.purgeGuestMedia = ClipStorage.purgeGuestMedia,
    this.storageSize = ClipStorage.totalStorageBytes,
  });

  final EventStore events;
  final SessionStore sessions;
  final Future<void> Function() purgeGuestMedia;
  final Future<int> Function() storageSize;

  @override
  State<EventOperationsScreen> createState() => _EventOperationsScreenState();
}

class _EventOperationsScreenState extends State<EventOperationsScreen> {
  bool _busy = false;
  int _storageBytes = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStorage());
  }

  Future<void> _loadStorage() async {
    final bytes = await widget.storageSize();
    if (!mounted) return;
    setState(() => _storageBytes = bytes);
  }

  Future<void> _editEvent(SpinEvent event) async {
    final planned = await openEventSetup(context, event);
    if (!mounted || planned == null) return;
    widget.events.start(planned);
  }

  Future<void> _closeEvent() async {
    final confirmed = await _confirm(
      context,
      title: 'CLOSE EVENT?',
      message:
          'New guests will need a new event plan. Tonight\'s settings stay as '
          'the next draft and the event is archived. Guest media is not deleted.',
      action: 'CLOSE EVENT',
    );
    if (!confirmed || !mounted) return;
    widget.events.close();
  }

  Future<void> _reuse(ArchivedEvent archived) async {
    final event = archived.event.copyWith(
      id: EventStore.newEventId(),
      createdAt: DateTime.now(),
    );
    widget.events.start(event);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${event.name} is the active event.')),
    );
  }

  Future<void> _clearArchive() async {
    final confirmed = await _confirm(
      context,
      title: 'CLEAR EVENT ARCHIVE?',
      message:
          'This removes saved event configurations from this device. It does '
          'not delete guest videos, music or logos.',
      action: 'CLEAR ARCHIVE',
    );
    if (!confirmed || !mounted) return;
    widget.events.clearArchive();
  }

  Future<void> _purgeGuestData() async {
    final confirmed = await _confirm(
      context,
      title: 'DELETE GUEST DATA & MEDIA?',
      message:
          'Permanently deletes guest names, phone numbers, source clips, '
          'finished spins, thumbnails and edit plans from SpinCut. Copies '
          'already saved to the device gallery must be deleted there separately.',
      action: 'DELETE EVERYTHING',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.purgeGuestMedia();
      await widget.sessions.clearAll();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _storageBytes = 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Guest data and private media deleted.')),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not finish deleting guest data: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.events, widget.sessions]),
      builder: (context, _) => Scaffold(
        backgroundColor: SpinColors.ink,
        appBar: AppBar(
          title: const Text(
            'EVENT OPERATIONS',
            style: TextStyle(letterSpacing: 1.5),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              _activeEvent(),
              const SizedBox(height: 18),
              const Text(
                'LOCAL ACTIVITY',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: Colors.white38,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  _stat('GUESTS', widget.sessions.sessions.length),
                  _stat('RENDERS', widget.sessions.renderCount),
                  _stat('HANDOFFS', widget.sessions.deliveryCount),
                  _stat('ARCHIVED', widget.events.archive.length),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Counts only. No guest identity is sent to analytics or telemetry.',
                style: TextStyle(fontSize: 11, color: Colors.white38),
              ),
              const SizedBox(height: 20),
              Text(
                'EVENT ARCHIVE  ${formatBytes(_storageBytes)} ON DEVICE',
                style: const TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: Colors.white38,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              if (widget.events.archive.isEmpty)
                const Text(
                  'Closed events appear here so their look can be reused.',
                  style: TextStyle(fontSize: 12, color: Colors.white38),
                )
              else
                for (final archived in widget.events.archive)
                  Card(
                    color: SpinColors.surfaceAlt,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(archived.event.name),
                      subtitle: Text(
                        'Closed ${_stamp(archived.closedAt)} · ${_look(archived.event)}',
                      ),
                      trailing: TextButton(
                        onPressed: () => _reuse(archived),
                        child: const Text('REUSE'),
                      ),
                    ),
                  ),
              if (widget.events.archive.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _clearArchive,
                    child: const Text('CLEAR ARCHIVE'),
                  ),
                ),
              const SizedBox(height: 20),
              const Text(
                'PRIVACY & RETENTION',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: Colors.white38,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Guest details and private media stay on this device until you '
                'delete them. Event music and logos are kept for reuse.',
                style: TextStyle(fontSize: 12, color: Colors.white54),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _purgeGuestData,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.delete_forever_outlined),
                label: Text(_busy ? 'DELETING…' : 'DELETE GUEST DATA & MEDIA'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: Colors.redAccent,
                  side: const BorderSide(color: Colors.redAccent),
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'DELIVERY',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: Colors.white38,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'This build saves locally and opens WhatsApp or another share '
                'app. QR guest links need a hosted delivery service and are not '
                'enabled.',
                style: TextStyle(fontSize: 12, color: Colors.white54),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _activeEvent() {
    final event = widget.events.current;
    return Card(
      color: SpinColors.surfaceAlt,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Colors.white12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              event?.name ?? 'NO ACTIVE EVENT',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              event == null
                  ? 'Plan an event before recording the next guest.'
                  : '${_look(event)} · started ${_stamp(event.createdAt)}',
              style: const TextStyle(fontSize: 12, color: Colors.white38),
            ),
            if (event != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _editEvent(event),
                      child: const Text('EDIT EVENT'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _closeEvent,
                      style: FilledButton.styleFrom(
                        backgroundColor: SpinColors.lime,
                        foregroundColor: SpinColors.ink,
                      ),
                      child: const Text('CLOSE EVENT'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, int value) => Expanded(
    child: Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: SpinColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            '$value',
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: SpinColors.lime,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(fontSize: 9, color: Colors.white38),
          ),
        ],
      ),
    ),
  );

  static String _look(SpinEvent event) => [
    event.hasMusic ? 'music' : 'no music',
    event.frame.isNone ? 'no frame' : event.frame.label,
    event.aspect.label,
  ].join(' · ');

  static String _stamp(DateTime time) =>
      '${time.year}-${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')} '
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('CANCEL'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
