# Music in SpinCut

One screen, one job: find the song, hear it, use it.

## The flow

1. **Open MUSIC.** The screen runs a trending search (Amapiano by default) so
   it never opens empty.
2. **Search or tap a chip.** Results come from Apple's iTunes Search API —
   no key, no account, storefront `ZA` so Amapiano and Afrobeats show up
   alongside international hits.
3. **Preview.** The play button streams the store's ~30-second clip.
4. **USE.** The preview is downloaded, re-encoded to a 192 kbps MP3 with
   FFmpeg (`libmp3lame`), written to app-private storage under
   `SpinCut/Music`, and returned to the event. The temporary download is
   deleted immediately.
5. **Trim.** The editor probes the MP3 and the host drags the start/end sliders
   to the part that goes under the spin.

Nothing in the render path touches the network: by the time a clip is recorded,
the audio is a local file.

## Why the preview is converted

The store serves previews as AAC inside an MP4 container. Phones can play that,
but the rest of the pipeline (probing, trimming, muxing) expects an audio file
on disk. Converting to MP3 normalises the container and gives a predictable
extension the editor and the renderer both understand.

## FFmpeg build

`pubspec.yaml` uses `ffmpeg_kit_flutter_new_converter_gpl`, which bundles:

- **x264** — the software H.264 encoder the renderer falls back to.
- **libmp3lame** — the MP3 encoder used for previews.

That package also pulls in GPL-licensed components (x264, x265), so the
distributed build is GPL 3.0. That is fine for this project's public repo; a
closed-source release would need the LGPL-only variant plus a different MP3
encoder.

## Licensing note

The 30-second preview is what the store publishes for preview playback. SpinCut
saves and re-encodes that clip locally so the booth can work offline. If the app
is ever sold or distributed at scale, move the search to a provider whose API
grants synchronisation rights (Epidemic Sound Connect, Artlist, Musicbed,
Rights Foundry) and keep the same screen: `DiscoveryService` returns results,
`PreviewAudio` saves them, the editor trims them. Only the provider changes.

## Files

- `lib/music/discovery_catalog.dart` — iTunes Search parsing and metadata.
- `lib/music/preview_audio.dart` — download + MP3 conversion.
- `lib/music/online_music_sheet.dart` — the search screen.
- `lib/music/online_music.dart` — the saved-track model.
- `test/music/` — search, conversion and screen tests.
