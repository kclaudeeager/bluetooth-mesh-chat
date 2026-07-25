# F4 — Presence + Typing/Recording Indicators Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Chats list and the chat screen show "online"; the chat screen (app bar) and chats list show "typing… / recording voice…" driven by a new direct-only, ephemeral, signed-plaintext `PacketType.status`.

**Architecture:** (Derisked by a multi-agent verify/design/attack workflow — decisions below cite its findings.) New `status(0x05)` packet type, 1-byte payload (0 stopped / 1 typing / 2 recording), ttl=1, flags=0, signed plaintext (no CryptoBox: header metadata is cleartext for every packet anyway; precedent: DELIVERED receipts). A new `MeshRouter.sendDirectEphemeral` sends on exactly the recipient's bound direct link — never flooded, never stored, silently dropped when no link. Old-version peers reject unknown packet types at decode and drop them silently (verified: `PacketType.fromWire` whitelist → `PacketFormatException` → caught in `_onFrame`) — mixed meshes are naturally safe. ChatService gains a `peerActivity` broadcast stream + debounced `sendActivityStatus`; UI hooks it to the composer/recorder, gated by F3's persisted `typingIndicatorsEnabledProvider`. "Online" needs no wire change: contact ∈ `router.directPeers`.

**Tech Stack:** pure-Dart core (packet/router/service) tested over `test/support/in_memory_network.dart`; Riverpod UI.

## Global Constraints

- `flutter analyze` clean and full `flutter test` green after every task (baseline = current branch green; never proceed on red).
- ONLY ONE `flutter test` invocation at a time (exit 144 ⇒ kill stray flutter_tester, re-run).
- Run all commands from project root. Branch: `feat/chat-ux-batch`.
- NO schema change in F4 (F5 owns schema v3).
- Wire constants (exact): `PacketType.status` wire byte `0x05`; payload length exactly 1; kinds 0/1/2, receiver ignores the whole packet for any other value or payload length ≠ 1 or flags ≠ 0.
- Timing constants (exact): sender refresh suppression window **2 s** (same-kind non-stopped repeats suppressed if < 2 s apart; kind changes and `stopped` always send); receiver expiry **6 s** (tolerates one lost refresh — attack finding).
- All send paths for status swallow ALL exceptions (BleTransport rethrows non-StateError plugin errors on dying links — attack finding); ephemeral loss is by design.
- Commit per task with the `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>` trailer.

---

### Task 1: Wire + builder — `PacketType.status`, optional ttl

**Files:**
- Modify: `lib/core/protocol/packet.dart` (PacketType enum, ~line 10)
- Modify: `lib/core/protocol/packet_builder.dart` (`build`, ~lines 23-34)
- Test: append to `test/core/protocol/packet_codec_test.dart` (or the enum's existing test file — locate `PacketType` tests first) and `test/core/protocol/packet_builder_test.dart` (create if absent, matching sibling style)

**Interfaces:**
- Produces: `status(0x05)` enum member (after `delivered(0x04)`); `PacketBuilder.build(..., int? ttl)` — `ttl ?? maxTtl`, `ArgumentError` if provided outside 1..255.

- [ ] **Step 1: Failing tests**

```dart
  test('status has wire value 0x05 and round-trips fromWire', () {
    expect(PacketType.status.wire, 0x05);
    expect(PacketType.fromWire(0x05), PacketType.status);
  });

  test('build honors an explicit ttl and rejects out-of-range', () async {
    // <existing builder fixture: identity + PacketBuilder>
    final p = await builder.build(
      type: PacketType.status,
      recipient: peer,
      payload: Uint8List.fromList([1]),
      ttl: 1,
    );
    expect(p.ttl, 1);

    final def = await builder.build(
      type: PacketType.status,
      recipient: peer,
      payload: Uint8List.fromList([1]),
    );
    expect(def.ttl, builder.maxTtl);

    expect(
      () => builder.build(
        type: PacketType.status,
        recipient: peer,
        payload: Uint8List.fromList([1]),
        ttl: 0,
      ),
      throwsArgumentError,
    );
  });
```

(Adapt fixture/signature details — `build` may be sync/async; copy the neighboring test's construction. Assertions stay.)

- [ ] **Step 2: RED** — run the two test files.

- [ ] **Step 3: Implement**

`packet.dart`: add `status(0x05),` immediately after `delivered(0x04),` with doc:

```dart
  /// Ephemeral typing/recording indicator (F4): 1-byte payload
  /// (0 stopped, 1 typing, 2 recording), always ttl=1 + flags=0, sent only
  /// on the recipient's own direct link (MeshRouter.sendDirectEphemeral) —
  /// never relayed, never stored, never persisted. Old-version peers drop
  /// unknown types at decode (PacketCodec), so mixed meshes are safe.
  status(0x05),
```

`packet_builder.dart` `build`: add `int? ttl` named param; validate `if (ttl != null && (ttl < 1 || ttl > 255)) throw ArgumentError.value(ttl, 'ttl', 'must be 1..255');`; use `ttl: ttl ?? maxTtl`. (Signature-safe: `signingBytes` zeroes the ttl byte — verified packet_codec.dart:94-100.)

- [ ] **Step 4: GREEN + gate + commit**

```bash
git add lib/core/protocol/ test/core/protocol/
git commit -m "feat(protocol): PacketType.status + optional ttl on PacketBuilder

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Router — `sendDirectEphemeral` + relay guard + announce-binding ttl gate

**Files:**
- Modify: `lib/core/mesh/mesh_router.dart`
- Test: append to `test/core/mesh/mesh_router_test.dart` (uses `test/support/in_memory_network.dart` + `test_nodes.dart` — follow existing multi-node test style)

**Interfaces:**
- Produces: `Future<bool> sendDirectEphemeral({required PacketType type, required DeviceId recipient, required Uint8List payload})`:
  - `if (type == PacketType.message) throw ArgumentError(...)` — a real throw, NOT an assert (asserts compile out in release — attack finding).
  - Reverse-lookup `_directPeers` for the PeerId whose value == recipient; none → return false (silent drop, no queue, no retry).
  - `_builder.build(type:, recipient:, payload:, ttl: 1)` flags 0; `_dedup.checkAndAdd(p.messageId)`; `_sendTo(link, _codec.encode(p))` wrapped in try/catch swallowing ALL exceptions (return true — it was dispatched; ephemeral loss is fine). Never `_fanOut`, never `_maybeStore`.
- `_maybeRelay` gains first line `if (p.type == PacketType.status) return;` — belt-and-braces: load-bearing against ttl re-inflation by an on-path attacker (ttl is unsigned by design; attack finding), and protects against a future caller misrouting status through `sendPacket`.
- `_handleAnnounce` binding gate: only bind a link slot (`_directPeers[from] = ...`) when `p.ttl == _maxTtl` (originator announces are always built with maxTtl; every relay decrements — so relayed announces can no longer steal an unbound link slot from the true neighbor; liveness heuristic, does not weaken P5-T3's sticky binding). KEEP the existing sticky `boundTo == null || boundTo == senderId` guard exactly as is.

- [ ] **Step 1: Failing tests** (three, in existing two/three-node harness style)

```dart
  test('sendDirectEphemeral delivers only on the direct link, is never '
      'relayed, and returns false when the recipient has no link', () async {
    // three nodes A - B - C in a line (A connected to B, B to C);
    // A and C are NOT directly connected. Contacts exchanged so
    // signatures verify (existing helper).
    // 1) A -> B status: B's delivered stream sees it.
    final ok = await a.router.sendDirectEphemeral(
      type: PacketType.status,
      recipient: bId,
      payload: Uint8List.fromList([1]),
    );
    expect(ok, isTrue);
    // <await pump>; expect B saw exactly one status packet, C saw none.

    // 2) A -> C (not a direct peer): returns false, nothing sent anywhere.
    final miss = await a.router.sendDirectEphemeral(
      type: PacketType.status,
      recipient: cId,
      payload: Uint8List.fromList([2]),
    );
    expect(miss, isFalse);
  });

  test('a status packet that somehow arrives with ttl>1 is still never '
      'relayed (type guard in _maybeRelay)', () async {
    // Craft/sign a status packet addressed to C with ttl 7 and inject it
    // into B via the in-memory network (existing raw-inject helper or
    // build via A's PacketBuilder with ttl: 7 and _sendTo-equivalent).
    // Expect: C never receives it; B does not relay.
  });

  test('sendDirectEphemeral throws for PacketType.message', () {
    expect(
      () => a.router.sendDirectEphemeral(
        type: PacketType.message,
        recipient: bId,
        payload: Uint8List(1),
      ),
      throwsArgumentError,
    );
  });

  test('a relayed announce (ttl < maxTtl) cannot bind an unbound link slot; '
      'the true neighbor announce (ttl == maxTtl) still binds', () async {
    // Existing announce-binding fixture from the P5-T3 spoof test — extend:
    // deliver a relayed announce (ttl maxTtl-1) on a fresh link first ->
    // directPeers must NOT bind; then the genuine ttl==maxTtl announce ->
    // binds as today.
  });
```

- [ ] **Step 2: RED.**

- [ ] **Step 3: Implement** per the Interfaces block. `sendDirectEphemeral` doc must state: ephemeral fire-and-forget; false = no live direct link; all transport errors swallowed by design.

- [ ] **Step 4: GREEN + full gate + commit**

```bash
git add lib/core/mesh/mesh_router.dart test/core/mesh/
git commit -m "feat(mesh): sendDirectEphemeral for status packets; relay guard; announce ttl bind gate

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: ChatService — activity stream + debounced sender

**Files:**
- Modify: `lib/services/chat_service.dart`
- Test: append to `test/services/chat_service_test.dart`

**Interfaces:**
- Produces (all on ChatService):
  - `enum PeerActivity { stopped, typing, recording }` (top-level in chat_service.dart; indices == wire kinds).
  - `class PeerActivityEvent { final DeviceId peer; final PeerActivity activity; const PeerActivityEvent(this.peer, this.activity); }`
  - `Stream<PeerActivityEvent> get peerActivity` — broadcast; controller closed in `stop()`.
  - Constructor gains `bool Function()? shareActivity` (default `() => true`) — composition root wires it to the F3 pref; keeps the class pure Dart.
  - `Future<void> sendActivityStatus(DeviceId to, PeerActivity activity)`:
    - return immediately if `!shareActivity()`;
    - debounce per recipient hex: suppress iff same activity && non-stopped && `now - last < 2s` (uses the existing injected clock);
    - `await router.sendDirectEphemeral(type: PacketType.status, recipient: to, payload: Uint8List.fromList([activity.index]))` inside try/catch swallowing everything; ignore the bool.
  - Inbound: `case PacketType.status:` in `_onDelivered`'s switch → `_onStatus(p)`: drop unless `p.recipientId == selfId` && `p.flags == 0` && `p.payload.length == 1` && `p.payload[0] <= 2` (strict receiver validation — attack finding on hostile flag bits); emit `PeerActivityEvent(p.senderId, PeerActivity.values[p.payload[0]])`. NO persistence, NO receipt.
- NOT in this task: no trailing-stopped inside `sendDm` (attack found it risks stranding `markStatus`; the receiver's 6 s expiry + the UI's explicit stopped signals cover it).

- [ ] **Step 1: Failing tests** (two-node fixture as in existing DM tests)

```dart
  group('activity status (typing/recording)', () {
    test('sendActivityStatus reaches only the direct peer and surfaces on '
        'peerActivity', () async {
      // b listens: expect one event (aId, PeerActivity.typing)
    });

    test('debounce: same-kind repeats within 2s are suppressed; kind '
        'changes and stopped always send', () async {
      // clock-injected fixture: typing @t0 sends; typing @t0+1s suppressed;
      // recording @t0+1.5s sends; stopped @t0+1.6s sends.
      // Assert via counting b's received events.
    });

    test('shareActivity=false sends nothing', () async { /* ... */ });

    test('malformed inbound status is ignored: wrong payload length, '
        'kind > 2, nonzero flags, wrong recipient', () async {
      // craft each via router/packet builder + raw inject; expect zero
      // events and no throw.
    });
  });
```

- [ ] **Step 2: RED.** — **Step 3: Implement.** — **Step 4: GREEN + gate + commit**

```bash
git add lib/services/chat_service.dart test/services/chat_service_test.dart
git commit -m "feat(chat): peerActivity stream + debounced typing/recording sender

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: Providers — online set + per-peer activity with expiry

**Files:**
- Modify: `lib/app/providers.dart`
- Test: append to `test/app/providers_test.dart`

**Interfaces:**
- Produces:
  - `final onlineContactsProvider = StreamProvider<Set<String>>(...)` — hex DeviceIds currently in `router.directPeers.values`; seeds once after `chatSystemProvider` resolves, re-emits on every `transport.peerEvents` event AND every `router.peerConnected` event (mirror `nearbyStateProvider`'s pattern exactly, including its `.future` await + `ref.onDispose` subscription handling).
  - `final peerActivityProvider = StreamProvider.family<PeerActivity, String>((ref, peerHex) ...)` — MUST `await ref.watch(chatServiceProvider.future)` (never capture via read — provider must rebuild when identity invalidation rebuilds the chat system; attack finding). Listens to `chatService.peerActivity` filtered to `peer.hex == peerHex`; emits the activity; arms a 6 s `Timer` per non-stopped event that emits `PeerActivity.stopped` on expiry; timer cancelled + subscription cancelled in `ref.onDispose` registered BEFORE subscribing (attack finding).
  - `final sendTypingSignalProvider = Provider<Future<void> Function(DeviceId, PeerActivity)>(...)`: returns a closure that awaits `chatServiceProvider.future` fresh on each call (never a captured instance) and calls `sendActivityStatus` — UI's single entry point.
  - The composition root wires `shareActivity: () => ref.read(typingIndicatorsEnabledProvider)` into the `ChatService(...)` construction inside `chatSystemProvider` (import `preferences.dart`). NOTE: `ref.read` inside the callback is against the container, evaluated per call — the persisted F3 pref, so process death keeps the user's choice (attack finding resolved by F3).
- [ ] **Step 1: Failing tests** — provider tests with the existing `providers_test.dart` harness (FakeSecureStorage, in-memory DB, NullTransport): `peerActivityProvider` emits typing then auto-expires to stopped after 6 s (fake async / clock pump); `onlineContactsProvider` reflects directPeers changes (use the harness's in-memory transport peer events if available; if the harness cannot drive peerEvents, test the provider body's mapping function extracted as a pure helper and note it).
- [ ] **Step 2: RED.** — **Step 3: Implement.** — **Step 4: GREEN + gate + commit**

```bash
git add lib/app/providers.dart test/app/providers_test.dart
git commit -m "feat(app): online + per-peer activity providers with expiry

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: UI — chat app bar status, composer/recorder hooks, chats list

**Files:**
- Modify: `lib/ui/chat/chat_screen.dart`, `lib/ui/home/home_screen.dart`
- Test: append to `test/ui/chat_screen_test.dart`, `test/ui/home_screen_test.dart`

**Interfaces / behavior:**
- Chat app bar (DM only, `peerId != null`): `AppBar(title: Column(...))` — title text + a subtitle `Text` keyed `chat-peer-status`: `'recording voice…'` if activity == recording, `'typing…'` if typing, `'online'` if peer hex ∈ `onlineContactsProvider` value, else empty (SizedBox.shrink).
- Composer hook: `TextField.onChanged` → if text non-empty, call `sendTypingSignalProvider` closure with `PeerActivity.typing` (provider-side debounce handles rate); arm/reset a 4 s idle `Timer` that sends `stopped`; ALSO send `stopped` when the field is cleared or a message is sent. The timer: cancelled in `dispose()` and its callback guards `if (!mounted) return;` BEFORE any ref use; never send from dispose itself (attack finding — expiry covers abandonment).
- Recorder hook: `_startRecording` success → send `recording`; `_stopToPreview`/`_cancelRecording` → send `stopped` (before any await-heavy work, fire-and-forget with `unawaited`).
- Chats list: in `_ConversationTile` (DM rows only): green dot (8 px `Container` with `BoxDecoration(shape: circle, color: Colors.green)` keyed `chats-online-dot-<contactId>`) shown when contact ∈ online set, placed before the title; subtitle swaps to `'typing…'`/`'recording voice…'` (keyed `chats-activity-<contactId>`) while that peer's activity is non-stopped, else the existing last-message preview.
- All new watches go through the Task 4 providers; overriding those providers in widget tests drives every state deterministically (no timers needed in tests except the idle-stop test, which uses `tester.pump(Duration)`).

- [ ] **Step 1: Failing widget tests** — app bar shows online/typing/recording per overridden provider values; typing in the composer triggers exactly one send closure call (inject a recording fake via `sendTypingSignalProvider.overrideWithValue`); 4 s idle pump sends stopped; mic start sends recording; chats list dot + activity line render per overrides.
- [ ] **Step 2: RED.** — **Step 3: Implement.** — **Step 4: GREEN + full gate + commit**

```bash
git add lib/ui/ test/ui/
git commit -m "feat(ui): online/typing/recording indicators in chat and chats list

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 6: F4 verification

- [ ] `flutter analyze && flutter test` full gate; `flutter build ios --no-codesign 2>&1 | tail -3`.
- [ ] Report honestly. Device-checkpoint items: real two-device typing/recording indicators, online dot latency, old⇄new mixed-version silence. Controller runs the whole-feature review.
