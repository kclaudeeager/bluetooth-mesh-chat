import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/crypto/crypto_box.dart';
import 'package:bluetooth_chat/core/file/chunker.dart';
import 'package:bluetooth_chat/core/file/file_transfer_codec.dart';
import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/core/protocol/fragmenter.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/in_memory_network.dart';
import '../../support/test_nodes.dart' show settle;

/// One node for FileTransferService tests: identity + MeshRouter (over
/// InMemoryNetwork) + a FileTransferService wired to it. Mirrors
/// `test/services/chat_service_test.dart`'s `ChatNode` pattern.
class FileNode {
  final Identity identity;
  final MeshRouter router;
  final ContactStore contacts;
  final FileTransferService fts;

  FileNode._(this.identity, this.router, this.contacts, this.fts);

  static Future<FileNode> create(
    InMemoryNetwork net,
    String name, {
    int chunkSize = 400,
    int ackEveryChunks = 4,
    bool Function(FileOffer, DeviceId)? shouldAccept,
    void Function(ReceivedFile)? onFileReceived,
    int maxIncomingFileBytes = 64 * 1024 * 1024,
    int maxConcurrentIncoming = 16,
  }) async {
    final identity = await Identity.generate(displayName: name);
    final contacts = InMemoryContactStore();
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: contacts,
    );
    await router.start();
    final fts = FileTransferService(
      identity: identity,
      router: router,
      contacts: contacts,
      chunkSize: chunkSize,
      ackEveryChunks: ackEveryChunks,
      shouldAccept: shouldAccept,
      onFileReceived: onFileReceived,
      maxIncomingFileBytes: maxIncomingFileBytes,
      maxConcurrentIncoming: maxConcurrentIncoming,
    );
    await fts.start();
    return FileNode._(identity, router, contacts, fts);
  }

  Future<DeviceId> get id => identity.deviceId;
}

/// A plain relay node: identity + MeshRouter only, no FileTransferService —
/// stands in for an intermediate hop that forwards packets it can't read.
class RelayNode {
  final Identity identity;
  final MeshRouter router;
  final ContactStore contacts;
  RelayNode._(this.identity, this.router, this.contacts);

  static Future<RelayNode> create(InMemoryNetwork net, String name) async {
    final identity = await Identity.generate(displayName: name);
    final contacts = InMemoryContactStore();
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: contacts,
    );
    await router.start();
    return RelayNode._(identity, router, contacts);
  }

  Future<DeviceId> get id => identity.deviceId;
}

/// The same transfer-level AAD `FileTransferService` computes internally
/// (`fileId ‖ senderId ‖ recipientId`) — replicated here (rather than
/// exported) so tests that hand-craft protocol traffic (integrity mismatch)
/// or attempt an out-of-band decrypt (relay-opaque) can reproduce it.
Uint8List fileAad(Uint8List fileId, DeviceId senderId, DeviceId recipientId) {
  return (BytesBuilder()
        ..add(fileId)
        ..add(senderId.bytes)
        ..add(recipientId.bytes))
      .toBytes();
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _isTerminalState(TransferState s) =>
    s == TransferState.complete ||
    s == TransferState.failed ||
    s == TransferState.cancelled;

/// Waits for [fileId]'s transfer on [svc] to reach a terminal state (already
/// terminal → resolves immediately), driving Dart's event loop forward via
/// plain `await` rather than guessing a `settle()` round count.
///
/// The `.timeout` is a machine-independent safety net, NOT a pacing knob: a
/// correct transfer resolves the instant it hits terminal (the stream fires
/// immediately), so a passing test never actually waits this long. It must
/// stay generous because the value is pure wall-clock — under a contended CI
/// runner executing many crypto-heavy (Ed25519, JIT) test isolates in
/// parallel, a multi-chunk transfer's real signing/verifying work can take
/// several seconds. A tight 5s cap here made the F7a concurrent-send test
/// flaky on CI while passing locally; 30s (flutter_test's default per-test
/// timeout) removes the machine-speed sensitivity without hiding a genuine
/// stall — a truly stuck transfer still fails, just later.
Future<TransferProgress> waitForTerminal(
    FileTransferService svc, Uint8List fileId) {
  final existing = svc.progressOf(fileId);
  if (existing != null && _isTerminalState(existing.state)) {
    return Future.value(existing);
  }
  return svc.events
      .firstWhere(
          (p) => _sameBytes(p.fileId, fileId) && _isTerminalState(p.state))
      .timeout(const Duration(seconds: 30));
}

/// True if [needle] appears contiguously anywhere in [haystack] (see
/// `chat_service_test.dart`'s identical helper).
bool _containsBytes(Uint8List haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

Uint8List _bytesOf(int length, {int seed = 0}) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) % 256));

void main() {
  group('FileTransferService: full transfer', () {
    test('A.sendFile(B) a multi-KB blob, forced into many chunks, arrives at '
        'B byte-identical and sha256-verified; A also reaches complete; '
        'progress reaches 100% on both ends', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 150);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 150, onFileReceived: (f) => received = f);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(3000); // -> ciphertext 3060B -> 21 chunks @150B

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'photo.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      final aDone = await waitForTerminal(a.fts, handle.fileId);

      expect(bDone.state, TransferState.complete);
      expect(aDone.state, TransferState.complete);
      expect(bDone.bytesTransferred, bDone.totalBytes);
      expect(aDone.bytesTransferred, aDone.totalBytes);
      expect(bDone.totalBytes, bytes.length);

      // onFileReceived callback fired with the same verified bytes — this is
      // the durable copy (a real composition root persists it to disk + DB
      // from here); the in-memory plaintext buffer is released right after
      // this fires (Task 1 hardening, buffer release — see the dedicated
      // group below), so it's no longer the source of truth post-terminal.
      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
      expect(await sha256Of(received!.bytes), equals(await sha256Of(bytes)));
      expect(received!.name, 'photo.bin');

      expect(b.fts.receivedBytes(handle.fileId), isNull);
      expect(b.fts.progressOf(handle.fileId)?.state, TransferState.complete);
    });
  });

  group('FileTransferService: resume after a reconnect', () {
    test('some chunks land, the link drops (rest are lost), reconnecting '
        'resumes from the bitmap and completes without re-sending already-'
        'acked chunks', () async {
      final net = InMemoryNetwork();

      // chunkSize=80 over 960 bytes of ciphertext (900 plaintext + 60
      // CryptoBox overhead) -> 12 chunks, deliberately well under
      // MeshRouter's per-peer inbound TokenBucket burst (40) so the rate
      // limiter stays completely inert -- the ONLY frames ever dropped are
      // the ones `net.dropAfter` drops. `ackEveryChunks` is set high so B
      // only ACKs once (on completion, or once nudged by the reconnect)
      // rather than repeatedly during the burst -- isolating the
      // reconnect-triggered resend so it can be counted precisely below.
      final a = await FileNode.create(net, 'A', chunkSize: 80, ackEveryChunks: 1000);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 80,
          ackEveryChunks: 1000,
          onFileReceived: (f) => received = f);

      final chunkSendLog = <int>[];
      final tap = net.node('TAP');
      tap.inbound.listen((f) {
        final full = Reassembler().accept(f.from, f.bytes);
        if (full == null) return;
        try {
          final decoded = const PacketCodec().decode(full);
          if (decoded.type == PacketType.fileChunk) {
            chunkSendLog.add(decodeChunk(decoded.payload).seq);
          }
        } on PacketFormatException {
          // ignore
        }
      });

      net.link('A', 'B');
      net.link('A', 'TAP');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(900, seed: 7); // -> ciphertext 960B -> 12 chunks

      // Enable the frame-loss primitive on the A->B direction only, right
      // before sending: allow the FILE_OFFER through plus the first 6
      // FILE_CHUNK frames, then drop everything else on that link (the
      // A->TAP direction is untouched, so `chunkSendLog` above still sees
      // every chunk A actually sends, dropped or not).
      net.dropAfter('A', 'B', 7);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'resume.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );

      // Let the initial burst fully resolve: B ends up with a genuinely
      // partial transfer (some chunks landed, the rest were dropped) --
      // deterministic because of `dropAfter`, independent of any real
      // rate-limiter/wall-clock timing.
      await settle();
      final bAfterCut = b.fts.progressOf(handle.fileId)!;
      expect(bAfterCut.state, isNot(TransferState.complete));
      expect(bAfterCut.bytesTransferred, greaterThan(0));
      expect(bAfterCut.bytesTransferred, lessThan(bAfterCut.totalBytes));
      final sentBeforeReconnect = chunkSendLog.length;

      // The link drops for real -- anything still missing is now truly
      // unreachable, not just rate-limited/dropped-by-the-test-hook.
      net.unlink('A', 'B');
      await settle();
      expect(b.fts.progressOf(handle.fileId)!.state,
          isNot(TransferState.complete));

      // Disable the frame loss and reconnect: MeshRouter re-announces both
      // ways, firing `peerConnected` on both routers, which drives
      // FileTransferService's resume (sender resends what's missing;
      // receiver re-sends its ACK, nudging the sender's stale bitmap view).
      net.clearDrop('A', 'B');
      net.link('A', 'B');

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      final aDone = await waitForTerminal(a.fts, handle.fileId);

      expect(bDone.state, TransferState.complete);
      expect(aDone.state, TransferState.complete);
      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
      // Released once surfaced via onFileReceived (Task 1 hardening).
      expect(b.fts.receivedBytes(handle.fileId), isNull);

      // Resume, not a from-scratch restart: only the handful of chunks B
      // never received are sent again after the reconnect -- nowhere near
      // a full second pass over all 12 seqs.
      final sentAfterReconnect = chunkSendLog.length - sentBeforeReconnect;
      expect(sentAfterReconnect, greaterThan(0));
      expect(sentAfterReconnect, lessThanOrEqualTo(9));
    });

    test('the OFFER is delivered but the ACCEPT is dropped: the sender is '
        'stuck offering and the receiver stuck accepted; reconnecting must '
        'resend the handshake (not just the ACK nudge) so the transfer '
        'still completes (P5 T2 / P3 review I2)', () async {
      final net = InMemoryNetwork();
      final a =
          await FileNode.create(net, 'A', chunkSize: 80, ackEveryChunks: 1000);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 80,
          ackEveryChunks: 1000,
          onFileReceived: (f) => received = f);

      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(300, seed: 31); // -> ciphertext 360B -> 5 chunks

      // Drop every B->A frame from now on: A's OFFER (A->B) still lands, so
      // B auto-accepts and tries to reply with FILE_ACCEPT -- but that
      // reply (B->A) never arrives.
      net.dropAfter('B', 'A', 0);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'stuck-accept.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );
      await settle();

      // B saw the offer and moved past `offering` (its own state starts at
      // `accepted`, see `_IncomingTransfer`) -- but its ACCEPT never
      // reached A, which is stuck `offering` with zero chunks sent.
      expect(b.fts.progressOf(handle.fileId)?.state, TransferState.accepted);
      expect(a.fts.progressOf(handle.fileId)?.state, TransferState.offering);

      // The link drops for real -- nothing outstanding can be delivered.
      net.unlink('A', 'B');
      await settle();
      expect(a.fts.progressOf(handle.fileId)?.state, TransferState.offering);

      // Reconnect: clear the drop and re-link, firing peerConnected both
      // ways. Bounded settle rounds only (no open-ended real-timer wait) --
      // if the handshake is never re-sent this simply stays stuck, which we
      // assert against directly rather than actually hanging the test.
      net.clearDrop('B', 'A');
      net.link('A', 'B');
      await settle(40);

      final aDone = a.fts.progressOf(handle.fileId)!;
      final bDone = b.fts.progressOf(handle.fileId)!;
      expect(aDone.state, TransferState.complete);
      expect(bDone.state, TransferState.complete);
      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
    });

    test('the very first OFFER never arrives at all: B has no transfer yet; '
        'reconnecting must make the sender re-send FILE_OFFER so the '
        'transfer starts (and completes) instead of never happening '
        '(P5 T2 / P3 review I2)', () async {
      final net = InMemoryNetwork();
      final a =
          await FileNode.create(net, 'A', chunkSize: 80, ackEveryChunks: 1000);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 80,
          ackEveryChunks: 1000,
          onFileReceived: (f) => received = f);

      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(300, seed: 41);

      // Drop every A->B frame from now on -- the very first FILE_OFFER
      // never arrives.
      net.dropAfter('A', 'B', 0);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'lost-offer.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );
      await settle();

      // A always locally transitions to `offering` once `sendFile` builds
      // the transfer, regardless of whether the OFFER packet actually
      // landed; B never saw anything at all.
      expect(a.fts.progressOf(handle.fileId)?.state, TransferState.offering);
      expect(b.fts.progressOf(handle.fileId), isNull);

      net.unlink('A', 'B');
      await settle();
      expect(b.fts.progressOf(handle.fileId), isNull);

      // Reconnect: clear the drop and re-link. Bounded settle rounds only.
      net.clearDrop('A', 'B');
      net.link('A', 'B');
      await settle(40);

      final aDone = a.fts.progressOf(handle.fileId)!;
      final bDone = b.fts.progressOf(handle.fileId)!;
      expect(aDone.state, TransferState.complete);
      expect(bDone.state, TransferState.complete);
      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
    });
  });

  group('FileTransferService: relay-opaque', () {
    test('A-R-B: the file reaches B, but R only ever sees ciphertext and '
        'cannot decrypt it even with the full reassembled box', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 100);
      final r = await RelayNode.create(net, 'R');
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 100, onFileReceived: (f) => received = f);

      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);

      net.link('A', 'R');
      net.link('R', 'B');
      net.link('R', 'TAP'); // sniff everything R relays
      await settle();

      final aId = await a.id;
      final bId = await b.id;
      final bytes = _bytesOf(1000, seed: 42);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'secret.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      expect(bDone.state, TransferState.complete);
      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
      // Released once surfaced via onFileReceived (Task 1 hardening).
      expect(b.fts.receivedBytes(handle.fileId), isNull);

      // Collect every FILE_CHUNK for this transfer as relayed through R,
      // and prove none of them contain the plaintext.
      final chunksSeen = <int, Uint8List>{};
      for (final f in tapFrames) {
        final full = Reassembler().accept(f.from, f.bytes);
        if (full == null) continue;
        final decoded = const PacketCodec().decode(full);
        if (decoded.type != PacketType.fileChunk) continue;
        final chunk = decodeChunk(decoded.payload);
        if (!_sameBytes(chunk.fileId, handle.fileId)) continue;
        chunksSeen[chunk.seq] = chunk.bytes;
        expect(_containsBytes(chunk.bytes, bytes.sublist(0, 32)), isFalse);
        expect(_containsBytes(chunk.bytes, bytes.sublist(500, 532)), isFalse);
      }
      expect(chunksSeen, isNotEmpty);

      // R cannot reconstruct the plaintext even with every chunk in hand:
      // reassemble the full sealed box as R saw it on the wire and try to
      // open it with R's own (wrong) X25519 key.
      final cipherLen = bytes.length + CryptoBox.minBoxLength;
      final totalChunks = chunkCountFor(cipherLen, 100);
      expect(chunksSeen, hasLength(totalChunks));
      final reconstructed = reassemble(chunksSeen, totalChunks);
      final aad = fileAad(handle.fileId, aId, bId);
      await expectLater(
        CryptoBox().decrypt(
          myX25519KeyPair: r.identity.x25519KeyPair,
          box: reconstructed,
          aad: aad,
        ),
        throwsA(isA<Object>()),
      );
    });
  });

  group('FileTransferService: integrity mismatch', () {
    test('a chunk that does not match the sealed box the sender actually '
        'encrypted fails the receiver\'s SHA-256 check: marked failed, '
        'FILE_CANCEL sent, nothing exposed as valid', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 100);
      final b = await FileNode.create(net, 'B', chunkSize: 100);
      net.link('A', 'B');
      await settle();

      final aId = await a.id;
      final bId = await b.id;

      // Hand-craft the protocol traffic (bypassing sendFile) so the
      // corruption is deterministic and independent of any real transfer
      // timing: a genuine FILE_OFFER for real plaintext, then every real
      // chunk EXCEPT one, which is corrupted before signing -- still a
      // validly-signed packet from a real, known contact (A), just with a
      // wrong chunk body, simulating a corrupted/buggy chunk in flight.
      final plaintext = _bytesOf(500, seed: 9);
      final plainSha = await sha256Of(plaintext);
      final fileId = newFileId();
      final aad = fileAad(fileId, aId, bId);
      final sealed = await CryptoBox().encryptFor(
        recipientX25519PublicKey: await b.identity.x25519PublicBytes,
        plaintext: plaintext,
        aad: aad,
      );
      final chunks = splitIntoChunks(sealed, 100);

      await a.router.sendPacket(
        type: PacketType.fileOffer,
        recipient: bId,
        payload: encodeOffer(FileOffer(
          fileId: fileId,
          name: 'bad.bin',
          mime: 'application/octet-stream',
          size: plaintext.length,
          sha256: plainSha,
        )),
      );
      await settle();

      for (var seq = 0; seq < chunks.length; seq++) {
        final bytes = seq == 2
            ? (Uint8List.fromList(chunks[seq])..[0] = chunks[seq][0] ^ 0xFF)
            : chunks[seq];
        await a.router.sendPacket(
          type: PacketType.fileChunk,
          recipient: bId,
          payload: encodeChunk(FileChunk(fileId: fileId, seq: seq, bytes: bytes)),
        );
      }

      final bDone = await waitForTerminal(b.fts, fileId);
      expect(bDone.state, TransferState.failed);
      expect(b.fts.receivedBytes(fileId), isNull);
    });
  });

  group('FileTransferService: cancel', () {
    test('sender cancels immediately after offering: both ends end '
        'cancelled, no chunk is ever sent, no bytes delivered', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 50);
      final b = await FileNode.create(net, 'B', chunkSize: 50);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(1000, seed: 3);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'x.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );
      // Cancel before yielding at all beyond sendFile's own return: A's
      // state flips to cancelled before any ACCEPT could ever be acted on.
      await handle.cancel();

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      final aDone = await waitForTerminal(a.fts, handle.fileId);

      expect(aDone.state, TransferState.cancelled);
      expect(bDone.state, TransferState.cancelled);
      expect(b.fts.receivedBytes(handle.fileId), isNull);
    });

    test('receiver cancels right after the offer arrives: both ends end '
        'cancelled, sender never completes a transfer, no bytes delivered',
        () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 50);
      final b = await FileNode.create(net, 'B', chunkSize: 50);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(1000, seed: 5);

      // Subscribe before sending so we can't miss B's very first progress
      // event -- which fires the moment B processes the OFFER, strictly
      // before B ever sends ACCEPT (so strictly before any chunk exists).
      final firstOnB = Completer<TransferProgress>();
      final sub = b.fts.events.listen((p) {
        if (!firstOnB.isCompleted) firstOnB.complete(p);
      });

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'y.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );
      final first = await firstOnB.future.timeout(const Duration(seconds: 5));
      await sub.cancel();
      expect(_sameBytes(first.fileId, handle.fileId), isTrue);

      await b.fts.cancelTransfer(handle.fileId);

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      final aDone = await waitForTerminal(a.fts, handle.fileId);

      expect(bDone.state, TransferState.cancelled);
      expect(aDone.state, TransferState.cancelled);
      expect(b.fts.receivedBytes(handle.fileId), isNull);
    });
  });

  group('FileTransferService: unknown recipient key', () {
    test('sendFile to a contact whose X25519 key is unknown is marked '
        "'failed' immediately and nothing is sent", () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A');
      final stranger = await Identity.generate(displayName: 'Stranger');
      final strangerId = await stranger.deviceId;

      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);
      net.link('A', 'TAP');
      await settle();

      final handle = await a.fts.sendFile(
        to: strangerId,
        name: 'z.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(100),
      );
      await settle();

      expect(a.fts.progressOf(handle.fileId)!.state, TransferState.failed);

      final sawOffer = tapFrames.any((f) {
        final full = Reassembler().accept('A', f.bytes);
        if (full == null) return false;
        return const PacketCodec().decode(full).type == PacketType.fileOffer;
      });
      expect(sawOffer, isFalse);
    });
  });

  group('FileTransferService: resource caps (P5 hardening, P3 review I1)', () {
    test('an OFFER whose size exceeds a tiny maxIncomingFileBytes cap is '
        'rejected: the receiver never creates/delivers the transfer, and '
        'the sender observes a cancel/failure', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 100);
      final b = await FileNode.create(net, 'B',
          chunkSize: 100, maxIncomingFileBytes: 500);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(2000, seed: 11); // well above the 500-byte cap

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'toobig.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );

      // Sender sees the rejection as a cancel/failure...
      final aDone = await waitForTerminal(a.fts, handle.fileId);
      expect(aDone.state, TransferState.failed);

      // ...and the receiver never even created a transfer for it (as
      // opposed to creating one and then marking it failed) -- there is
      // nothing to report, ever, for this fileId, and no bytes delivered.
      await settle();
      expect(b.fts.progressOf(handle.fileId), isNull);
      expect(b.fts.receivedBytes(handle.fileId), isNull);
    });

    test('with a small maxConcurrentIncoming, the (N+1)-th concurrent offer '
        'is rejected while the first N proceed', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 100);
      final b = await FileNode.create(net, 'B',
          chunkSize: 100, maxConcurrentIncoming: 2);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;

      // Hand-craft bare FILE_OFFERs (no chunks ever sent) so each incoming
      // transfer sits in `accepted` indefinitely -- isolating the
      // concurrency cap from any transfer actually completing.
      Future<Uint8List> offerOnly(int seed) async {
        final fileId = newFileId();
        final plaintext = _bytesOf(50, seed: seed);
        final sha = await sha256Of(plaintext);
        await a.router.sendPacket(
          type: PacketType.fileOffer,
          recipient: bId,
          payload: encodeOffer(FileOffer(
            fileId: fileId,
            name: 'f$seed.bin',
            mime: 'application/octet-stream',
            size: plaintext.length,
            sha256: sha,
          )),
        );
        await settle();
        return fileId;
      }

      final id1 = await offerOnly(1);
      final id2 = await offerOnly(2);
      final id3 = await offerOnly(3);

      // First N (=2) accepted and tracked...
      expect(b.fts.progressOf(id1)?.state, TransferState.accepted);
      expect(b.fts.progressOf(id2)?.state, TransferState.accepted);
      // ...the (N+1)-th never gets a transfer at all.
      expect(b.fts.progressOf(id3), isNull);
    });
  });

  group('FileTransferService: buffer release after completion', () {
    test('after a completed incoming transfer surfaces via onFileReceived, '
        'the in-memory plaintext is released (receivedBytes -> null) but '
        'progressOf still reports complete', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 60);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 60, onFileReceived: (f) => received = f);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(300, seed: 21);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'small.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      expect(bDone.state, TransferState.complete);

      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));

      expect(b.fts.receivedBytes(handle.fileId), isNull);
      expect(b.fts.progressOf(handle.fileId)?.state, TransferState.complete);
    });
  });

  group('FileTransferService: view-once (F5 T3)', () {
    /// Decodes every `FILE_OFFER` frame seen on [tap] into raw payload
    /// bytes, keyed by the offer's fileId hex — lets a test inspect exactly
    /// what went over the wire (flags byte presence, sha256 bytes) rather
    /// than only what the decoded `FileOffer` reports.
    Map<String, Uint8List> collectOfferPayloads(List<InboundFrame> frames) {
      final out = <String, Uint8List>{};
      for (final f in frames) {
        final full = Reassembler().accept(f.from, f.bytes);
        if (full == null) continue;
        final Packet decoded;
        try {
          decoded = const PacketCodec().decode(full);
        } on PacketFormatException {
          continue;
        }
        if (decoded.type != PacketType.fileOffer) continue;
        final offer = decodeOffer(decoded.payload);
        out[FileTransferServiceTestHex.hex(offer.fileId)] = decoded.payload;
      }
      return out;
    }

    test('view-once file A->B round-trips with ReceivedFile.viewOnce==true, '
        'and the wire OFFER carries a zeroed sha256 plus a flags byte with '
        'the view-once bit set', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 150);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 150, onFileReceived: (f) => received = f);

      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);

      net.link('A', 'B');
      net.link('A', 'TAP');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(3000, seed: 55);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'secret.jpg',
        mime: 'image/jpeg',
        bytes: bytes,
        viewOnce: true,
      );

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      final aDone = await waitForTerminal(a.fts, handle.fileId);

      expect(bDone.state, TransferState.complete);
      expect(aDone.state, TransferState.complete);
      expect(bDone.viewOnce, isTrue);
      expect(aDone.viewOnce, isTrue);

      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
      expect(received!.viewOnce, isTrue);

      final offers = collectOfferPayloads(tapFrames);
      final payload = offers[FileTransferServiceTestHex.hex(handle.fileId)];
      expect(payload, isNotNull);
      // fileId(16) + size(8) + sha256(32) + nameLen(2) + name + mimeLen(2) +
      // mime + flags(1) -- the trailing flags byte is present (non-zero
      // flags), one byte longer than a flagless offer of the same shape.
      final expectedLenWithoutFlags =
          16 + 8 + 32 + 2 + 'secret.jpg'.length + 2 + 'image/jpeg'.length;
      expect(payload!.length, expectedLenWithoutFlags + 1);
      expect(payload.last & FileOfferFlags.viewOnce, isNot(0));
      final wireSha = payload.sublist(24, 56);
      expect(wireSha, equals(Uint8List(32))); // 32 zero bytes -- never the
      // plaintext hash for a view-once offer (attack fix: a flooded
      // cleartext content fingerprint would survive local deletion).
      expect(wireSha, isNot(equals(await sha256Of(bytes))));
    });

    test('a non-view-once transfer still carries the real plaintext sha256 '
        'on the wire (offer has no trailing flags byte) and still verifies '
        'it on receipt (regression)', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 150);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 150, onFileReceived: (f) => received = f);

      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);

      net.link('A', 'B');
      net.link('A', 'TAP');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(3000, seed: 66);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'photo.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
      );

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      expect(bDone.state, TransferState.complete);
      expect(bDone.viewOnce, isFalse);
      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
      expect(received!.viewOnce, isFalse);

      final offers = collectOfferPayloads(tapFrames);
      final payload = offers[FileTransferServiceTestHex.hex(handle.fileId)];
      expect(payload, isNotNull);
      final expectedLenWithoutFlags = 16 +
          8 +
          32 +
          2 +
          'photo.bin'.length +
          2 +
          'application/octet-stream'.length;
      // No trailing flags byte at all -- byte-identical in shape to the
      // pre-view-once wire format (mixed-version compatibility).
      expect(payload!.length, expectedLenWithoutFlags);
      final wireSha = payload.sublist(24, 56);
      expect(wireSha, equals(await sha256Of(bytes)));
    });

    test('reconnect re-offer preserves the view-once flag: the very first '
        'OFFER never arrives, then reconnecting re-sends it and B still '
        'ends up with a view-once file', () async {
      final net = InMemoryNetwork();
      final a =
          await FileNode.create(net, 'A', chunkSize: 80, ackEveryChunks: 1000);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 80,
          ackEveryChunks: 1000,
          onFileReceived: (f) => received = f);

      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);

      net.link('A', 'B');
      net.link('A', 'TAP');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(300, seed: 77);

      // Drop every A->B frame from now on -- the very first FILE_OFFER
      // never arrives at B, but A->TAP is untouched so the attempt is still
      // observable on the wire.
      net.dropAfter('A', 'B', 0);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'once.jpg',
        mime: 'image/jpeg',
        bytes: bytes,
        viewOnce: true,
      );
      await settle();

      expect(a.fts.progressOf(handle.fileId)?.state, TransferState.offering);
      expect(b.fts.progressOf(handle.fileId), isNull);

      final firstAttemptOffers = collectOfferPayloads(tapFrames);
      final firstAttempt =
          firstAttemptOffers[FileTransferServiceTestHex.hex(handle.fileId)];
      expect(firstAttempt, isNotNull);
      expect(firstAttempt!.last & FileOfferFlags.viewOnce, isNot(0));

      net.unlink('A', 'B');
      await settle();
      expect(b.fts.progressOf(handle.fileId), isNull);

      // Reconnect: clear the drop and re-link, firing peerConnected and
      // driving `_sendOffer`'s resume re-send.
      net.clearDrop('A', 'B');
      net.link('A', 'B');
      await settle(40);

      final aDone = a.fts.progressOf(handle.fileId)!;
      final bDone = b.fts.progressOf(handle.fileId)!;
      expect(aDone.state, TransferState.complete);
      expect(bDone.state, TransferState.complete);
      expect(bDone.viewOnce, isTrue);
      expect(received, isNotNull);
      expect(received!.bytes, equals(bytes));
      expect(received!.viewOnce, isTrue);

      // The re-offer that actually landed at B still carries the flag (and
      // still a zeroed sha256).
      final laterOffers = collectOfferPayloads(tapFrames);
      final resent =
          laterOffers[FileTransferServiceTestHex.hex(handle.fileId)];
      expect(resent, isNotNull);
      expect(resent!.last & FileOfferFlags.viewOnce, isNot(0));
      final wireSha = resent.sublist(24, 56);
      expect(wireSha, equals(Uint8List(32)));
    });
  });

  group('FileTransferService: concurrent send during transfer (F7a bug)', () {
    test('sending a DM mid-file-transfer should NOT abort the transfer - '
        'transfer should resume/complete', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 80, ackEveryChunks: 1000);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 80,
          ackEveryChunks: 1000,
          onFileReceived: (f) => received = f);

      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final fileBytes = _bytesOf(4000, seed: 99); // -> ciphertext 4060B -> 51 chunks @80B

      // Start file transfer
      final handle = await a.fts.sendFile(
        to: bId,
        name: 'big_file.bin',
        mime: 'application/octet-stream',
        bytes: fileBytes,
      );

      // Immediately send a DM during the transfer (before waiting for completion)
      // This should interleave with the file transfer chunks
      await a.router.sendPacket(
        type: PacketType.message,
        recipient: bId,
        payload: Uint8List.fromList(utf8.encode('concurrent message')),
        flags: PacketFlags.encrypted,
      );

      // Wait for transfer to complete
      final bDone = await waitForTerminal(b.fts, handle.fileId);
      final aDone = await waitForTerminal(a.fts, handle.fileId);

      // BUG: transfer should complete, not fail/get stuck
      // Current buggy behavior: transfer gets stuck or fails
      expect(bDone.state, TransferState.complete,
          reason: 'Receiver should complete transfer despite concurrent DM');
      expect(aDone.state, TransferState.complete,
          reason: 'Sender should complete transfer despite concurrent DM');
      expect(received, isNotNull);
      expect(received!.bytes, equals(fileBytes));
    });

    test('sending multiple DMs mid-file-transfer should NOT abort the transfer', () async {
      final net = InMemoryNetwork();
      final a = await FileNode.create(net, 'A', chunkSize: 80, ackEveryChunks: 1000);
      ReceivedFile? received;
      final b = await FileNode.create(net, 'B',
          chunkSize: 80,
          ackEveryChunks: 1000,
          onFileReceived: (f) => received = f);

      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final fileBytes = _bytesOf(1000, seed: 100);

      final handle = await a.fts.sendFile(
        to: bId,
        name: 'big_file.bin',
        mime: 'application/octet-stream',
        bytes: fileBytes,
      );

      await settle(10);

      // Send multiple DMs during transfer
      for (int i = 0; i < 3; i++) {
        await a.router.sendPacket(
          type: PacketType.message,
          recipient: bId,
          payload: Uint8List.fromList(utf8.encode('concurrent message $i')),
          flags: PacketFlags.encrypted,
        );
        await settle(2);
      }

      final bDone = await waitForTerminal(b.fts, handle.fileId);
      final aDone = await waitForTerminal(a.fts, handle.fileId);

      expect(bDone.state, TransferState.complete,
          reason: 'Receiver should complete transfer despite multiple concurrent DMs');
      expect(aDone.state, TransferState.complete,
          reason: 'Sender should complete transfer despite multiple concurrent DMs');
      expect(received, isNotNull);
      expect(received!.bytes, equals(fileBytes));
    });
  });
}

/// Tiny standalone hex helper for keying offer payloads by fileId in the
/// view-once tests above -- mirrors `FileTransferService._hex` (private, so
/// not reusable directly) without needing to expose it.
abstract final class FileTransferServiceTestHex {
  static String hex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
