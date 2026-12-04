# SpinCut

A 360°/boomerang video booth for events. Plan the night once — song, frame,
shape and default spin — then record guest after guest and hand each of them a
finished, shareable spin.

## The flow

1. **Plan the event** — one song, one border, one crop, one default motion.
   A one-tap look preset fills the common choices for you.
2. **Add a guest** — a name and a WhatsApp number.
3. **Record or import** — every clip inherits the event's look.
4. **Render** — trim, apply the spin and share the finished loop.

## Music

**SEARCH MUSIC** opens a search over mainstream music, powered by Apple's
public iTunes Search API (no key, no account). The screen opens on a trending
search so there is always something to hear.

- **Find** — search any song, artist or mood, or tap a trending chip.
- **Preview** — play the ~30-second clip to check it is the right record.
- **USE** — SpinCut downloads the preview, re-encodes it to a 192 kbps MP3 with
  FFmpeg, saves it in app-private storage and hands it to the event, where the
  start/end trimmer picks the part that goes under the spin.

The download is deleted straight after conversion; only the MP3 stays, so a
render never depends on the network. See [docs/MUSIC.md](docs/MUSIC.md) for the
details and the licensing note.

## Build and test

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```

Release APK:

```powershell
flutter build apk --release
```

The APK lands at `build\app\outputs\flutter-apk\app-release.apk`.

## iOS

iOS needs macOS/Xcode. The free route is an unsigned IPA built on Codemagic,
then signed on the recipient's machine with Sideloadly and their own free Apple
ID (7-day expiry). Full steps: [docs/IOS_INSTALL.md](docs/IOS_INSTALL.md).

## Project layout

- `lib/session/` — event plan, guest sessions, event setup screen
- `lib/music/` — mainstream search, preview-to-MP3 conversion, music screen
- `lib/ui/` — theme, home, editor, shared panels
- `lib/render/` — FFmpeg spin renderer
- `test/` — model, render, storage and widget tests
