# Installing SpinCut on iPhone

Windows cannot compile iOS. `flutter build ipa` only runs on macOS with Xcode.
The project is fully prepared for iOS, so the compile just has to happen on a
Mac — a **free cloud Mac** is enough.

---

## Route A — Free: Codemagic + Sideloadly (recommended)

Codemagic gives **500 free macOS build minutes per month**, no credit card.
This is the route that works without an Apple Developer account.

**Trade-off:** the install expires after **7 days** and must be re-signed with
the same Apple ID. Fine for your own phone and demos; not for customers.

### A1. Build the unsigned IPA on Codemagic

1. Sign in at <https://codemagic.io/> with GitHub and add the
   `Eco187/Spincut` repository as an app.
2. Codemagic reads `codemagic.yaml` automatically. Select the
   **SpinCut iOS Unsigned Build** workflow and press **Start new build**.
3. When it finishes, download the **`SpinCut-unsigned.ipa`** artifact.

The config already:
- enables Swift Package Manager (the project has no Podfile),
- runs `flutter build ios --release --no-codesign`,
- zips `Payload/Runner.app` into `SpinCut-unsigned.ipa`.

### A2. Install with Sideloadly on Windows

1. Install **Sideloadly** and **iTunes** (or the Apple Devices app) on Windows.
2. Connect the iPhone by USB and tap **Trust**.
3. Drag `SpinCut-unsigned.ipa` into Sideloadly.
4. Enter your **Apple ID**; Sideloadly creates a free signing certificate.
5. Press **Start**. On the phone, trust the developer:
   **Settings → General → VPN & Device Management → [your Apple ID] → Trust**.
6. Open **SpinCut**.

Re-sign every 7 days by repeating A2 (the IPA itself does not change).

### Sending it to someone else

Send them the `SpinCut-unsigned.ipa` **and** the A2 steps. They sign it with
**their own** Apple ID on their own Windows/Mac. There is no free “tap a link
and it installs” for iPhone — Apple requires signing, and a free signature is
tied to the person who signs it.

---

## Route B — Paid Apple Developer Program ($99/year)

This is the route for testers or customers, and the only way to get a true
“send a link, tap to install” experience.

1. Enroll at <https://developer.apple.com/programs/> (individual approval is
   usually 24–48 hours).
2. Set your **Team** for the Runner target in Xcode or Codemagic. The bundle ID
   is `com.spincut.app.spincut`; change it consistently if it is taken.
3. Distribute:

   | Method | Who can install | Expiry | Notes |
   |---|---|---|---|
   | **TestFlight** | Up to 10,000 external testers via a link | 90 days per build | Best for customers |
   | **Ad Hoc** | Up to 100 registered device UDIDs/year | 1 year | Collect each UDID first |
   | **App Store** | Anyone | — | Requires Apple review |

   TestFlight is the least friction: build → upload to App Store Connect →
   invite by email or public link → testers install through TestFlight.

---

## About GitHub Actions

`.github/workflows/ios-unsigned-ipa.yml` is included and correct, but **macOS
runners are not available on this GitHub account**: macOS jobs are cancelled
before a runner is assigned, while Linux jobs run fine. GitHub macOS minutes
require a payment method / spending limit. If that is enabled later, the
workflow will build the same unsigned IPA. Until then, use Codemagic.

## What is already configured

- Bundle ID: `com.spincut.app.spincut`
- Deployment target: iOS 15.0
- Camera and photo-library usage strings in `ios/Runner/Info.plist`
- Export-compliance flag (`ITSAppUsesNonExemptEncryption = false`)
- Privacy manifest: `ios/Runner/PrivacyInfo.xcprivacy`
- Swift Package Manager wiring for Flutter plugins (no Podfile required)
- `codemagic.yaml` unsigned-IPA workflow

## Notes

- Audio recording is off (`kRecordWithAudio = false`), so no microphone
  permission is requested.
- Rendered spins are shared through the iOS share sheet; they are not written
  to the Photos library.
- If a cloud build fails with a CocoaPods error, confirm the
  `flutter config --enable-swift-package-manager` step ran before `pub get`.
