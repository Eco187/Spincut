# Installing SpinCut on iPhone

Windows cannot compile iOS. `flutter build ipa` only runs on macOS with Xcode,
and this machine has neither. The project is fully prepared for iOS, so the
compile just has to happen on a Mac — a cloud one is enough.

There are two realistic routes. Pick one.

---

## Route A — Free, no Apple Developer account (7-day builds)

Use a cloud macOS runner to make an **unsigned IPA**, then sign it locally with
[Sideloadly](https://sideloadly.io/) and a normal Apple ID.

**Trade-off:** the install expires after **7 days** and must be re-signed. Free
Apple IDs are also limited to 3 apps and 10 app IDs. Fine for your own phone and
quick demos; not for customers.

### A1. Build the IPA in the cloud

The repo already contains `.github/workflows/ios-unsigned-ipa.yml`.

1. Create a **private** GitHub repository and push this project to it.
2. Open the repo → **Actions** → **iOS unsigned IPA** → **Run workflow**.
3. Wait ~10–20 minutes. Download the **SpinCut-unsigned-ipa** artifact.
4. Unzip it. You get `SpinCut-unsigned.ipa`.

If you would rather not use GitHub, Codemagic (free tier) can run the same
steps: `flutter config --enable-swift-package-manager`, `flutter pub get`,
`flutter build ios --release --no-codesign`, then zip `Payload/Runner.app`.

### A2. Install with Sideloadly on Windows

1. Install **Sideloadly** and **iTunes** (or the Apple Devices app) on Windows.
2. Connect the iPhone by USB and tap **Trust**.
3. Drag `SpinCut-unsigned.ipa` into Sideloadly.
4. Enter your **Apple ID**; Sideloadly creates a free signing certificate.
5. Press **Start**. When prompted on the phone, trust the developer:
   **Settings → General → VPN & Device Management → [your Apple ID] → Trust**.
6. Open **SpinCut**.

Re-sign every 7 days by repeating A2 (the IPA itself does not change).

---

## Route B — Paid Apple Developer Program ($99/year)

This is the route for testers or customers.

1. Enroll at <https://developer.apple.com/programs/> (individual enrollment is
   usually approved in 24–48 hours).
2. In Xcode (or the cloud runner), set your **Team** for the Runner target.
   The bundle ID is already `com.spincut.app.spincut`; if it is taken, change it
   in `ios/Runner.xcodeproj` and `ios/Runner/Info.plist` consistently.
3. Choose how to distribute:

   | Method | Who can install | Expiry | Notes |
   |---|---|---|---|
   | **TestFlight** | Up to 10,000 external testers via a link | 90 days per build | Best for customers; needs App Store Connect |
   | **Ad Hoc** | Up to 100 registered device UDIDs per year | 1 year | Collect each iPhone's UDID first |
   | **App Store** | Anyone | — | Requires Apple review |

   TestFlight is the least friction: build → upload to App Store Connect →
   invite by email or public link → testers install through the TestFlight app.

---

## What is already configured

- Bundle ID: `com.spincut.app.spincut`
- Deployment target: iOS 15.0
- Camera and photo-library usage strings in `ios/Runner/Info.plist`
- Export-compliance flag (`ITSAppUsesNonExemptEncryption = false`)
- Privacy manifest: `ios/Runner/PrivacyInfo.xcprivacy`
- Swift Package Manager wiring for Flutter plugins (no Podfile required)
- Unsigned-IPA GitHub Actions workflow

## Notes

- Audio recording is off (`kRecordWithAudio = false`), so no microphone
  permission is requested.
- Rendered spins are shared through the iOS share sheet; they are not written
  to the Photos library.
- If the build fails on the cloud runner with a CocoaPods error, confirm the
  `flutter config --enable-swift-package-manager` step ran before `pub get`.
