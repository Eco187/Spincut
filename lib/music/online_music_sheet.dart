import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../storage/clip_storage.dart';
import '../ui/theme/spin_theme.dart';
import 'discovery_catalog.dart';
import 'online_music.dart';
import 'preview_audio.dart';

/// Opens the music screen and returns the saved MP3, or null if the host
/// backed out.
///
/// The screen is a search box over mainstream music. A result plays a 30-second
/// preview, and USE downloads that preview, converts it to MP3 on the phone and
/// hands the file straight to the event's trimmer.
Future<OnlineTrack?> openOnlineMusicSheet(BuildContext context) =>
    Navigator.of(context).push<OnlineTrack>(
      MaterialPageRoute(builder: (_) => const OnlineMusicSheet()),
    );

class OnlineMusicSheet extends StatefulWidget {
  const OnlineMusicSheet({
    super.key,
    this.discovery,
    this.preview,
    this.musicDirectory,
    this.autoSearch = 'Amapiano',
  });

  final DiscoveryService? discovery;
  final PreviewAudio? preview;

  /// Where the converted MP3 lands. Defaults to app-private music storage;
  /// tests point it at a temp folder.
  final Future<String> Function()? musicDirectory;

  /// The shelf that greets the host, so the screen never opens empty.
  final String? autoSearch;

  @override
  State<OnlineMusicSheet> createState() => _OnlineMusicSheetState();
}

class _OnlineMusicSheetState extends State<OnlineMusicSheet> {
  late final DiscoveryService _discovery =
      widget.discovery ?? DiscoveryService();
  late final PreviewAudio _preview = widget.preview ?? PreviewAudio();
  late final Future<String> Function() _musicDirectory =
      widget.musicDirectory ?? ClipStorage.musicPath;

  final _search = TextEditingController();

  List<DiscoveryTrack> _results = const [];
  String _query = '';
  bool _loading = false;
  String? _error;

  AudioPlayer? _player;
  String? _playingKey;
  String? _downloadingId;

  /// Guards against an older search landing after a newer one.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    final term = widget.autoSearch?.trim() ?? '';
    if (term.isNotEmpty) {
      _search.text = term;
      unawaited(_runSearch(term));
    }
  }

  @override
  void dispose() {
    _search.dispose();
    final player = _player;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  /// Created on first preview rather than in [initState], so opening the music
  /// screen never touches the audio plugin until the host asks to hear
  /// something.
  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final player = AudioPlayer();
    player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playingKey = null);
    });
    _player = player;
    return player;
  }

  Future<void> _stopPreview() async {
    await _player?.stop();
    if (mounted && _playingKey != null) setState(() => _playingKey = null);
  }

  Future<void> _togglePreview(DiscoveryTrack track) async {
    final key = track.id;
    final player = _ensurePlayer();
    if (_playingKey == key) {
      await _stopPreview();
      return;
    }
    setState(() {
      _error = null;
      _playingKey = key;
    });
    try {
      await player.stop();
      await player.play(UrlSource(track.previewUrl));
    } on Object {
      if (!mounted) return;
      setState(() {
        _playingKey = null;
        _error = 'That preview would not play. Try another song.';
      });
    }
  }

  Future<void> _use(DiscoveryTrack track) async {
    if (_downloadingId != null) return;
    setState(() {
      _downloadingId = track.id;
      _error = null;
    });
    try {
      await _stopPreview();
      final directory = await _musicDirectory();
      final saved = await _preview.save(track, directory);
      if (!mounted) return;
      Navigator.pop(context, saved);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _downloadingId = null;
        _error = error is OnlineMusicException
            ? error.message
            : 'That song could not be saved. Try again.';
      });
    }
  }

  Future<void> _runSearch(String term) async {
    final query = term.trim();
    if (query.isEmpty) return;
    final generation = ++_generation;
    setState(() {
      _query = query;
      _loading = true;
      _error = null;
    });
    await _stopPreview();
    try {
      final results = await _discovery.search(query);
      if (!mounted || generation != _generation) return;
      setState(() => _results = results);
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = const [];
        _error = error is DiscoveryException
            ? error.message
            : 'Search is unavailable right now. Try again in a moment.';
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _searchFor(String term) {
    _search.text = term;
    _search.selection = TextSelection.collapsed(offset: term.length);
    unawaited(_runSearch(term));
  }

  void _submit() {
    FocusScope.of(context).unfocus();
    unawaited(_runSearch(_search.text));
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Scaffold(
      backgroundColor: SpinColors.ink,
      appBar: AppBar(
        title: const Text('MUSIC', style: TextStyle(letterSpacing: 2)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
          children: [
            const Text(
              'Find the sound of the night.',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: SpinColors.text,
              ),
            ),
            const SizedBox(height: 3),
            const Text(
              'Search any song, hear the preview, then USE it. SpinCut saves '
              'the audio as an MP3 you can trim.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: SpinColors.textDim,
              ),
            ),
            const SizedBox(height: 14),
            _SearchField(
              controller: _search,
              loading: _loading,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              onSearch: _submit,
              onClear: () {
                _search.clear();
                setState(() {});
              },
            ),
            const SizedBox(height: 12),
            _TrendingChips(selected: _query, onSelect: _searchFor),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _ErrorBanner(message: _error!),
            ],
            const SizedBox(height: 18),
            if (_loading && results.isEmpty) ...[
              const SizedBox(height: 40),
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(height: 12),
              const Center(
                child: Text(
                  'Finding songs…',
                  style: TextStyle(fontSize: 12, color: SpinColors.textDim),
                ),
              ),
            ] else if (results.isEmpty) ...[
              _Empty(
                message: _query.isEmpty
                    ? 'Search for a song, an artist or a mood to start.'
                    : 'No songs matched “$_query”. Try another spelling or a '
                          'different artist.',
              ),
            ] else ...[
              _SectionLabel(
                _query.isEmpty
                    ? 'SONGS'
                    : 'RESULTS FOR “${_query.toUpperCase()}”',
                '${results.length} songs · 30s preview',
              ),
              const SizedBox(height: 10),
              for (final track in results)
                _TrackRow(
                  track: track,
                  playing: _playingKey == track.id,
                  downloading: _downloadingId == track.id,
                  busy: _downloadingId != null,
                  onPreview: () => unawaited(_togglePreview(track)),
                  onUse: () => unawaited(_use(track)),
                ),
            ],
            const SizedBox(height: 10),
            const Text(
              'Previews are about 30 seconds and are converted to MP3 on this '
              'phone. Trim the part you want in the editor.',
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
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.loading,
    required this.onChanged,
    required this.onSubmitted,
    required this.onSearch,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool loading;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onSearch;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    textInputAction: TextInputAction.search,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    decoration: InputDecoration(
      isDense: true,
      hintText: 'Drake, Amapiano, Afrobeats…',
      prefixIcon: const Icon(Icons.search_rounded, size: 20),
      suffixIcon: loading
          ? const Padding(
              padding: EdgeInsets.all(13),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (controller.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: onClear,
                  ),
                IconButton(
                  tooltip: 'Search',
                  icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                  onPressed: onSearch,
                ),
              ],
            ),
    ),
  );
}

class _TrendingChips extends StatelessWidget {
  const _TrendingChips({required this.selected, required this.onSelect});

  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final term in DiscoveryService.trendingTerms)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: Icon(
                Icons.trending_up_rounded,
                size: 15,
                color: term == selected ? SpinColors.ink : SpinColors.mint,
              ),
              label: Text(term),
              selected: term == selected,
              showCheckmark: false,
              onSelected: (_) => onSelect(term),
              backgroundColor: SpinColors.surfaceHigh,
              selectedColor: SpinColors.mint,
              labelStyle: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: term == selected ? SpinColors.ink : SpinColors.text,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: term == selected
                      ? SpinColors.mint
                      : SpinColors.outline,
                ),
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
      Flexible(
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.3,
            color: SpinColors.mint,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Text(
        caption,
        style: const TextStyle(fontSize: 10, color: SpinColors.textFaint),
      ),
    ],
  );
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    required this.track,
    required this.playing,
    required this.downloading,
    required this.busy,
    required this.onPreview,
    required this.onUse,
  });

  final DiscoveryTrack track;
  final bool playing;
  final bool downloading;
  final bool busy;
  final VoidCallback onPreview;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    final accent = playing || downloading ? SpinColors.lime : SpinColors.mint;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        gradient: SpinColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: playing || downloading ? accent : SpinColors.outline,
          width: playing || downloading ? 1.4 : 1,
        ),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: SizedBox(
              width: 54,
              height: 54,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  track.artworkUrl.isEmpty
                      ? _artFallback()
                      : Image.network(
                          track.artworkUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _artFallback(),
                        ),
                  Material(
                    color: Colors.black38,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onPreview,
                      child: Center(
                        child: Icon(
                          playing
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                    ),
                  ),
                ],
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
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  track.displayArtist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: SpinColors.textDim,
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    _Badge(
                      downloading ? 'MP3' : '30s',
                      downloading ? SpinColors.lime : SpinColors.spark,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        downloading
                            ? 'Saving and converting…'
                            : track.genre.isEmpty
                            ? track.subtitle
                            : track.genre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9,
                          color: SpinColors.textFaint,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 68,
            height: 42,
            child: FilledButton(
              onPressed: busy ? null : onUse,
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

  Widget _artFallback() => const ColoredBox(
    color: SpinColors.surfaceHigh,
    child: Icon(Icons.album_rounded, color: SpinColors.textFaint),
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, this.color);

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label.toUpperCase(),
      style: TextStyle(
        fontSize: 9,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.8,
        color: color,
      ),
    ),
  );
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: SpinColors.danger.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: SpinColors.danger.withValues(alpha: 0.4)),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, color: SpinColors.danger, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: SpinColors.text, fontSize: 12),
          ),
        ),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36),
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
      ],
    ),
  );
}
