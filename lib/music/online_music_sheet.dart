import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../storage/clip_storage.dart';
import '../ui/theme/spin_theme.dart';
import 'music_catalog.dart';
import 'online_music.dart';

/// Opens the music library and returns the downloaded track, or null if the
/// guest backed out.
///
/// Kept under the old name so the event screen does not have to care that the
/// screen changed from "search the web" to "pick from a shelf".
Future<OnlineTrack?> openOnlineMusicSheet(BuildContext context) =>
    Navigator.of(context).push<OnlineTrack>(
      MaterialPageRoute(builder: (_) => const OnlineMusicSheet()),
    );

/// The music library: a ready shelf of royalty-free tracks first, search
/// second.
///
/// The old screen opened on an empty search box, which made the operator type
/// before they could hear anything. Here every track is already listed, play
/// previews it, and USE downloads it and returns to the event in one tap.
class OnlineMusicSheet extends StatefulWidget {
  const OnlineMusicSheet({super.key, this.service});

  final OnlineMusicService? service;

  @override
  State<OnlineMusicSheet> createState() => _OnlineMusicSheetState();
}

class _OnlineMusicSheetState extends State<OnlineMusicSheet> {
  late final OnlineMusicService _service;
  final _search = TextEditingController();
  final _player = AudioPlayer();

  String _query = '';
  String? _playingId;
  String? _downloadingId;
  String? _error;
  bool _searching = false;
  List<OnlineTrack> _remote = const [];

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? OnlineMusicService();
    _player.onPlayerComplete.listen((_) {
      if (mounted && _playingId != null) setState(() => _playingId = null);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    unawaited(_player.dispose());
    super.dispose();
  }

  List<BuiltInTrack> get _library =>
      kBuiltInTracks.where((track) => track.matches(_query)).toList();

  Future<void> _togglePreview(BuiltInTrack track) async {
    if (_playingId == track.id) {
      await _player.stop();
      if (mounted) setState(() => _playingId = null);
      return;
    }
    setState(() {
      _error = null;
      _playingId = track.id;
    });
    try {
      await _player.stop();
      await _player.play(UrlSource(track.downloadUrl));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _playingId = null;
        _error = 'Could not preview that track: $error';
      });
    }
  }

  Future<void> _toggleRemotePreview(OnlineTrack track) async {
    if (_playingId == track.id) {
      await _player.stop();
      if (mounted) setState(() => _playingId = null);
      return;
    }
    setState(() {
      _error = null;
      _playingId = track.id;
    });
    try {
      await _player.stop();
      await _player.play(UrlSource(track.downloadUrl));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _playingId = null;
        _error = 'Could not preview that track: $error';
      });
    }
  }

  Future<void> _use(OnlineTrack track) async {
    if (_downloadingId != null) return;
    setState(() {
      _downloadingId = track.id;
      _error = null;
    });
    try {
      final directory = await ClipStorage.musicPath();
      final downloaded = await _service.download(track, directory);
      if (!mounted) return;
      await _player.stop();
      if (!mounted) return;
      Navigator.pop(context, downloaded);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _downloadingId = null;
        _error = error.toString();
      });
    }
  }

  Future<void> _searchWeb() async {
    final query = _search.text.trim();
    if (query.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await _service.search(query);
      if (!mounted) return;
      setState(() => _remote = results);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = _library;
    return Scaffold(
      backgroundColor: SpinColors.ink,
      appBar: AppBar(
        title: const Text('MUSIC', style: TextStyle(letterSpacing: 2)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            _Header(
              controller: _search,
              searching: _searching,
              onChanged: (value) => setState(() {
                _query = value;
                if (value.trim().isEmpty) _remote = const [];
              }),
              onSearch: () => unawaited(_searchWeb()),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: SpinColors.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: SpinColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: SpinColors.danger,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            color: SpinColors.text,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  if (library.isNotEmpty) ...[
                    const _SectionLabel(
                      'BUILT-IN LIBRARY',
                      'Ready to use · no searching',
                    ),
                    const SizedBox(height: 10),
                    for (final track in library)
                      _TrackRow(
                        title: track.title,
                        subtitle: track.subtitle,
                        badge: track.mood,
                        playing: _playingId == track.id,
                        downloading: _downloadingId == track.id,
                        onPreview: () => unawaited(_togglePreview(track)),
                        onUse: () => unawaited(
                          _use(track.toOnlineTrack()),
                        ),
                      ),
                  ] else
                    _Empty(
                      message: _query.trim().isEmpty
                          ? 'The library is empty.'
                          : 'No built-in track matches “$_query”.',
                      onSearch: _query.trim().isEmpty
                          ? null
                          : () => unawaited(_searchWeb()),
                    ),
                  if (_searching) ...[
                    const SizedBox(height: 18),
                    const Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ],
                  if (_remote.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    const _SectionLabel(
                      'MORE FROM THE WEB',
                      'Wikimedia Commons',
                    ),
                    const SizedBox(height: 10),
                    for (final track in _remote)
                      _TrackRow(
                        title: track.title,
                        subtitle: track.credit,
                        badge: 'WEB',
                        playing: _playingId == track.id,
                        downloading: _downloadingId == track.id,
                        onPreview: () => unawaited(
                          _toggleRemotePreview(track),
                        ),
                        onUse: () => unawaited(_use(track)),
                      ),
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    'Every track is royalty-free. The artist credit is saved '
                    'with your event and travels with the finished spin.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: SpinColors.textFaint,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.controller,
    required this.searching,
    required this.onChanged,
    required this.onSearch,
  });

  final TextEditingController controller;
  final bool searching;
  final ValueChanged<String> onChanged;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Pick a song. Press play to hear it, then USE.',
          style: TextStyle(fontSize: 12, color: SpinColors.textDim),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: controller,
          textInputAction: TextInputAction.search,
          onChanged: onChanged,
          onSubmitted: (_) => onSearch(),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Filter the library, or search the web',
            prefixIcon: const Icon(Icons.music_note_rounded, size: 20),
            suffixIcon: searching
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: 'Search the web',
                    icon: const Icon(Icons.travel_explore_rounded, size: 20),
                    onPressed: onSearch,
                  ),
            filled: true,
            fillColor: SpinColors.surfaceAlt,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: SpinColors.outline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: SpinColors.outline),
            ),
          ),
        ),
      ],
    ),
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title, this.caption);

  final String title;
  final String caption;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.3,
          color: SpinColors.lime,
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10, color: SpinColors.textFaint),
        ),
      ),
    ],
  );
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.playing,
    required this.downloading,
    required this.onPreview,
    required this.onUse,
  });

  final String title;
  final String subtitle;
  final String badge;
  final bool playing;
  final bool downloading;
  final VoidCallback onPreview;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
    decoration: BoxDecoration(
      gradient: SpinColors.card,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
        color: playing ? SpinColors.lime : SpinColors.outline,
        width: playing ? 1.4 : 1,
      ),
    ),
    child: Row(
      children: [
        Material(
          color: playing
              ? SpinColors.lime
              : SpinColors.mint.withValues(alpha: 0.14),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPreview,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                color: playing ? SpinColors.ink : SpinColors.lime,
                size: 26,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: SpinColors.textDim,
                ),
              ),
              const SizedBox(height: 5),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: SpinColors.mint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  badge.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                    color: SpinColors.mint,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 74,
          height: 40,
          child: FilledButton(
            onPressed: downloading ? null : onUse,
            style: FilledButton.styleFrom(
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.8,
              ),
            ),
            child: downloading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: SpinColors.ink,
                    ),
                  )
                : const Text('USE'),
          ),
        ),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.message, this.onSearch});

  final String message;
  final VoidCallback? onSearch;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 40),
    child: Column(
      children: [
        const Icon(
          Icons.library_music_outlined,
          size: 40,
          color: SpinColors.textFaint,
        ),
        const SizedBox(height: 10),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: SpinColors.textDim),
        ),
        if (onSearch != null) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onSearch,
            icon: const Icon(Icons.travel_explore_rounded, size: 18),
            label: const Text('SEARCH THE WEB'),
          ),
        ],
      ],
    ),
  );
}
