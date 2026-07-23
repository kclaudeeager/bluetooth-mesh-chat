# Phase 4: Wi-Fi + QR Share to App-less Devices (WebShareService) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task.

**Goal:** Let a user share file(s) from the app to ANY browser-capable device (no app required) over the local network, via a temporary token-protected HTTP server + a QR code the recipient scans.

**Architecture:** A new pure-Dart `WebShareService` (`lib/web_share/`) runs a `shelf` HTTP server bound to the device's LAN/hotspot IP on a random high port, serving a token-scoped download page + file bytes, with single-use-ish token, auto-expiry, and a live download counter. It is NOT a `Transport` (unrelated to the BLE mesh). A Riverpod provider exposes it; a "Share to anyone" UI picks files, shows the QR + URL + live status, and (when there's no network) guides the user to enable a hotspot. Verifiable end-to-end with a real Dart HTTP client hitting the local server — no BLE, no device needed.

**Tech Stack:** `shelf` (HTTP server), `shelf_router` (routing) OR hand-rolled routing, `network_info_plus` (LAN/hotspot IP), `qr_flutter` (already a dep — QR display), `file_picker` (already a dep), `connectivity_plus`/`network_info_plus` for network state.

## Global Constraints

- Dart SDK ^3.11.0; dot-shorthand syntax as used in this codebase; Material 3, `Theme.colorScheme` only.
- `flutter analyze` clean; TDD; frequent commits. New Riverpod composition providers use `retry: _noRetry` if they project a composition root; standalone providers as appropriate.
- lib/core/* stays frozen (unrelated to this phase).
- The server MUST bind to the LAN/hotspot IP (not just localhost) so other devices can reach it, but MUST be token-scoped and auto-expiring so it isn't an open file server.
- Security model (confirmed): plain HTTP over the local network, protected by a random unguessable URL token + auto-expiry (default 5 min) + explicit user stop. No TLS.
- Network model (confirmed): same Wi-Fi/LAN is the primary path; when there's no usable network, the UI walks the user through enabling their **personal hotspot** (iOS/Android forbid starting it programmatically — this is guided/manual), then binds to the hotspot IP.
- Scope: SEND only (app → app-less device downloads). Receiving FROM app-less devices is out of scope for P4.
- iOS: `shelf` binding to the LAN IP needs the local-network entitlement/usage string — add `NSLocalNetworkUsageDescription` to Info.plist (and, if required by iOS for the bind, a Bonjour services key — verify during T1/T4 and note it).

---

## File Structure

- `lib/web_share/web_share_service.dart` — the `shelf` server + session/token/expiry logic (pure Dart).
- `lib/web_share/share_session.dart` — value types: `ShareSession` (id, token, port, urls, files, state, downloadCount), `ShareFile` (name, mime, size, byte source).
- `lib/web_share/network_address.dart` — an injectable `NetworkAddressProvider` wrapping `network_info_plus` (returns the LAN/hotspot IPv4), so tests inject a fake.
- `lib/web_share/download_page.dart` — builds the mobile-friendly HTML download page (pure function of the file list + token; unit-testable string).
- `lib/app/providers.dart` — add `webShareServiceProvider` + `networkAddressProvider`.
- `lib/ui/share/share_screen.dart` — pick files → QR + URL + live download count + Stop; hotspot-guidance state.
- `lib/ui/home/…` — a "Share to anyone" entry point (AppBar action or FAB).
- Tests under `test/web_share/` and `test/ui/share_screen_test.dart`.

---

### Task 1: WebShareService core — shelf server, token, expiry, download counting (pure Dart, TDD)

**Files:** Create `lib/web_share/web_share_service.dart`, `lib/web_share/share_session.dart`; Test `test/web_share/web_share_service_test.dart`.

**Interfaces (Produces):**
- `class ShareFile { final String name; final String mime; final int size; final Future<List<int>> Function() readBytes; }`
- `class ShareSession { final String id; final String token; final int port; final String host; final List<ShareFile> files; ShareSessionState state; int downloadCount; Uri urlFor(...); Uri get baseUrl; }` with `enum ShareSessionState { serving, expired, stopped }`.
- `class WebShareService { Future<ShareSession> start({required String host, required List<ShareFile> files, Duration ttl = const Duration(minutes: 5), int Function()? portPicker, String Function()? tokenGen}); Future<void> stop(); Stream<ShareSession> get updates; }`

**Behavior + tests (over a REAL shelf server + `package:http` client, no BLE, no device):**
- `start()` binds a shelf server to `host:port` (host from the caller; in tests use `InternetAddress.loopbackIPv4`/`127.0.0.1`), random high port (injectable `portPicker`), random token (injectable `tokenGen`). Routes:
  - `GET /s/<token>` → the HTML download page listing files (name, human size, download links). Wrong/missing token → 404 (do NOT reveal existence).
  - `GET /s/<token>/f/<index>` → streams that file's bytes with `Content-Disposition: attachment; filename="..."`, correct `Content-Type` and `Content-Length`; increments `downloadCount` and emits on `updates`. Out-of-range index → 404.
  - Any path without the valid token → 404.
- TDD tests: a real `http.get` to `/s/<token>` returns 200 + the page containing each filename; `/s/<token>/f/0` returns the exact bytes (assert byte-equality) + right headers; a wrong token returns 404; after `ttl` elapses (inject a short ttl, e.g. 100ms, and `await`), requests return 410/404 and `state == expired`; `stop()` closes the server (subsequent requests fail to connect) and `state == stopped`; `downloadCount`/`updates` reflect each successful file GET.
- Use a monotonic timer for expiry; do NOT read wall-clock in pure logic beyond what a test can control (accept an injectable clock or a `Timer`-based expiry that a test can trigger by awaiting the short ttl).

### Task 2: Network address detection + download-page HTML (injectable, TDD)

**Files:** Create `lib/web_share/network_address.dart`, `lib/web_share/download_page.dart`; Tests `test/web_share/network_address_test.dart` (light), `test/web_share/download_page_test.dart`.

**Interfaces (Produces):**
- `abstract class NetworkAddressProvider { Future<NetworkAddress?> currentIpv4(); }` returning `class NetworkAddress { final String ip; final NetworkKind kind; }` with `enum NetworkKind { wifi, hotspot, other, none }`. Real impl `NetworkInfoPlusAddressProvider` over `network_info_plus` (`getWifiIP()` etc.). A `FakeNetworkAddressProvider` for tests/composition overrides.
- `String buildDownloadPageHtml({required List<ShareFile> files, required String token})` — a pure function returning a small, mobile-viewport HTML page (inline CSS, no external assets) with a file list and `/s/<token>/f/<i>` links.

**Tests:** `buildDownloadPageHtml` includes every filename, a human-readable size, and a correct per-file link containing the token; escapes filenames (no HTML injection via a `"><script>` filename). `NetworkAddressProvider` real impl is thin (light/no unit test beyond compile); the fake is used elsewhere.

### Task 3: Providers + wiring

**Files:** Modify `lib/app/providers.dart`; Test `test/app/web_share_providers_test.dart`.

- `networkAddressProvider` (Provider<NetworkAddressProvider>, real impl; overridable in tests).
- `webShareServiceProvider` (Provider<WebShareService>, disposes/stops the server on `ref.onDispose`).
- Test: overriding `networkAddressProvider` with a fake + resolving `webShareServiceProvider` gives a usable service; starting a session over 127.0.0.1 serves a file (mirror T1 wiring through the providers once).

### Task 4 (device-checkpoint): Share UI — pick → QR + URL + live status + hotspot guidance

**Files:** Create `lib/ui/share/share_screen.dart`; add an entry point in `lib/ui/home/…`; Test `test/ui/share_screen_test.dart`.

- Entry point: a "Share to anyone" action (AppBar icon `Icons.wifi`/`Icons.qr_code`, key `home-webshare-button`) → pushes `ShareScreen` (key `share-screen`).
- Flow: tap "Pick files" (`file_picker`, `withData: true`) → resolve the network address via `networkAddressProvider`:
  - If `NetworkKind.wifi`/`hotspot`/`other` with an IP → start `WebShareService` bound to that IP, show a **QR** (`qr_flutter`, key `share-qr`) of the URL, the short **URL text** (selectable, key `share-url`), the file list, a **live "N downloads"** counter (watch `WebShareService.updates`), and a **Stop** button (key `share-stop-button`) that stops the server and pops.
  - If `NetworkKind.none` (no network) → show a **hotspot-guidance** panel (key `share-no-network`) explaining "connect both devices to the same Wi-Fi, or turn on your Personal Hotspot and have the other device join it," with a "Retry" button that re-checks the network. (No programmatic hotspot start — OS-restricted.)
- Widget tests (override `webShareServiceProvider` with a fake session emitter + `networkAddressProvider` with a fake): picking files with a wifi address shows the QR + URL + file list; the download counter updates when the fake emits; Stop calls the service's stop; a `none` network shows the hotspot-guidance panel with Retry. Do NOT run a real server or file_picker in widget tests.

### Task 5: Deps + iOS local-network + whole-branch review

- pubspec: add `shelf` (+ `shelf_router` if used), `network_info_plus`. `flutter pub get`.
- iOS: add `NSLocalNetworkUsageDescription` to `ios/Runner/Info.plist` (and a Bonjour `NSBonjourServices` key ONLY if iOS requires it to bind/serve — verify empirically during `flutter build ios`; note the outcome). `flutter build ios --no-codesign` must compile.
- Whole-branch review, then merge.

## Verification

- Here: `flutter analyze` clean; `flutter test` green (WebShareService tests prove a real browser-style `http` client downloads the exact file bytes through the token-scoped, expiring server; UI tests cover the QR/URL/counter/stop/no-network states). `flutter build ios --no-codesign` compiles with the new deps + Info.plist.
- User (device): on the same Wi-Fi, pick a file → scan the QR from a second phone/laptop with no app → download it in the browser; verify wrong/expired URL fails; try the hotspot path when off-Wi-Fi.

## Deferred to later: receiving FROM app-less devices (upload), multi-file zip, HTTPS.
