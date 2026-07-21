# Device Testing Checklist (Phase 2b)

BLE radio behavior (advertise, scan, connect, GATT throughput) cannot be
exercised in CI or on a simulator/emulator — there is no real Bluetooth
radio there. This checklist is the actual gate for Phase 2b: it must be run
by a human on real hardware before the mesh transport can be considered
working.

**Primary target: iOS (iPhone + iPad).** Two physical iOS devices are the
main test rig for this phase. An Android path is included below as an
alternative/secondary check.

---

## 1. iOS — prerequisites

1. Open `ios/Runner.xcworkspace` in Xcode (not `Runner.xcodeproj`).
2. Select the `Runner` target → **Signing & Capabilities**:
   - Enable **Automatically manage signing**.
   - Set **Team** to your Apple ID / personal team.
   - Xcode will mint a free development provisioning profile; no paid
     Apple Developer account is required for on-device debug installs.
3. Connect the iPhone (and separately, the iPad) via cable, trust the Mac
   on the device if prompted, and select it as the run destination.
4. Build & run once from Xcode (`Cmd+R`) or via
   `flutter run -d <device-id>` for each device. On first install, iOS
   will refuse to launch the app until you trust the developer
   certificate:
   **Settings → General → VPN & Device Management → \[your Apple ID\] →
   Trust**.
5. Repeat for the second device. Both devices need the app installed
   before discovery testing (§3) is meaningful.

Do this for **both** the iPhone and the iPad.

## 2. First launch / onboarding

On each device, fresh install:

- [ ] Onboarding screen appears (not straight to Home).
- [ ] A Bluetooth permission prompt appears; tap **Allow** (this is the
  `NSBluetoothAlwaysUsageDescription` prompt — declining it means the
  mesh cannot start; see §8 for what that looks like now that it's
  tolerated instead of crashing).
- [ ] Set a display name and complete onboarding; Home screen appears
  (Chats + Nearby tabs).

## 3. Discovery

With both devices' apps in the **foreground** and Bluetooth on:

- [ ] Open the **Nearby** tab on Device A. Device B appears in the
  contact/nearby list within a few seconds (peripheral advertising +
  central scanning both need to be running — the app does this
  automatically once BleTransport starts).
- [ ] Same check on Device B for Device A.
- [ ] The nearby indicator shows "Reachable now" (not "Not in range")
  once the two links up.

If discovery doesn't happen within ~30s: toggle Bluetooth off/on on both
devices, and confirm both apps show the permission as granted (Settings →
Bluetooth Chat → Bluetooth, on iOS).

## 4. Direct message (DM)

- [ ] From Device A's Nearby tab, tap Device B's contact tile to open a
  chat.
- [ ] Send a text message from A.
- [ ] Message arrives on Device B's Chats tab / chat screen.
- [ ] Back on Device A, the message's delivery tick progresses
  sending → sent → delivered (the delivered tick requires B's receipt to
  round-trip back to A — should happen within a couple seconds while both
  devices stay in range and foregrounded).
- [ ] Reply from B to A; confirm it arrives and ticks the same way.

## 5. Encryption sanity (conceptual — not directly observable on-device)

DMs are end-to-end encrypted (X25519 + the CryptoBox construction); a
relaying third device cannot decrypt in transit. This is proven by the
automated test suite (`test/services/chat_service_test.dart`, notably the
"relay cannot read DM plaintext" and "tampered header AAD" cases), not by
anything visible in the UI. On-device, there is nothing further to
"verify" for encryption beyond confirming delivery works (§4) — there is
no plaintext-on-the-wire indicator to check by hand.

## 6. QR fingerprint verification

- [ ] On Device A, open **Show my code** (your own QR fingerprint).
- [ ] On Device B, open A's contact detail (long-press A's tile in Nearby)
  and choose **Scan**, then point the camera at Device A's QR code
  (grant the camera permission if prompted —
  `NSCameraUsageDescription` on iOS).
- [ ] On a fingerprint match, Device B's contact detail for A flips to
  **Verified**.
- [ ] Repeat in the other direction (A scans B) if you want both sides
  marked verified.
- [ ] Sanity-check the negative path once: if you can, scan an
  intentionally wrong/old code (e.g. from a stale screenshot) and confirm
  it reports a fingerprint mismatch rather than silently verifying.

## 7. Nearby (broadcast) channel

- [ ] From Device A's Nearby tab, tap the **Nearby** broadcast row and
  send a message.
- [ ] Confirm it appears in Device B's Nearby channel too (this is a
  signed-but-unencrypted broadcast — anyone on the mesh can read it, by
  design).

## 8. Bluetooth-off / permission-denied behavior (Task 6)

This phase changed the composition root so a transport start failure
(Bluetooth off, or the permission prompt denied) is tolerated instead of
crashing the app:

- [ ] Turn Bluetooth off (Control Center or Settings) *before* launching
  the app, or deny the Bluetooth permission prompt on first launch.
- [ ] Confirm the app still reaches the Home screen normally (Chats /
  Nearby tabs render; no hard error screen).
- [ ] Confirm Nearby stays empty / "Not in range" for everyone (expected —
  the mesh simply has no radio to work with).
- [ ] Turn Bluetooth back on and relaunch the app; discovery (§3) should
  now work again.

## 9. Offline / store-and-forward (needs a 3rd device — skip if unavailable)

Store-and-forward lets an offline recipient receive a DM once they come
back into mesh range, relayed by whichever device held it.

- [ ] With three devices (A, B, C — e.g. borrow a second iPhone, or use
  the Android path below for the third), get A and C into range of B but
  out of direct range of each other (or just turn C's Bluetooth off to
  simulate "offline").
- [ ] A sends a DM to C while C is unreachable.
- [ ] Bring C back into range (or turn its Bluetooth back on).
- [ ] Confirm C eventually receives the stored message via B's relay.

If a third device isn't available, skip this section — it isn't required
to sign off on the two-device iPhone/iPad pair, but should be tried at
least once before considering the mesh's relay path fully validated.

## 10. Known iOS limitations

- **Keep both apps foregrounded during testing.** iOS aggressively
  throttles/suspends background BLE central scanning and peripheral
  advertising; `UIBackgroundModes` (`bluetooth-central`,
  `bluetooth-peripheral`, added this phase) lets the app keep an existing
  *connection* alive and receive on subscribed characteristics in the
  background, and lets a backgrounded peripheral continue advertising —
  but it does **not** give background scanning the same reliability as
  foreground scanning. Initial discovery of a **new** peer is
  foreground-only in practice; established links may survive a brief
  backgrounding.
- Don't expect a background relay chain (A→B→C) to work reliably unless
  at minimum the *relaying* device B is foregrounded. Treat all
  background behavior as best-effort for this phase, not a guarantee.
- If a device is locked (not just backgrounded), iOS may suspend
  Bluetooth activity entirely depending on iOS version and power state.

---

## Android path (alternative / secondary)

If Android devices are available instead of (or in addition to) iOS:

1. Build a debug APK: `flutter build apk --debug` (or `flutter run -d
   <device-id>` to install + launch directly). The debug APK is at
   `build/app/outputs/flutter-apk/app-debug.apk`.
2. Enable **Developer options → USB debugging** on each Android phone,
   connect via USB, and `flutter install` (or copy the APK over and
   install manually / `adb install -r app-debug.apk`).
3. On first launch, grant the Bluetooth permissions (Android 12+: Nearby
   devices; older: Location, required for BLE scan results even though
   this app doesn't use location data).
4. Run through §2–§9 above the same way; Android's BLE background limits
   differ from iOS (a foreground service backs relaying — see
   `AndroidManifest.xml`'s `FOREGROUND_SERVICE_CONNECTED_DEVICE`), so
   background behavior is not expected to match §10's iOS caveats exactly.

---

## Recording results

When you run this checklist, jot down: device models + OS versions, which
sections passed/failed, and anything unexpected (discovery latency,
delivery latency, any crash — file/screenshot it). This is the actual
acceptance gate for Phase 2b's BLE transport; nothing here can be
verified without real hardware.
