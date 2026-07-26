import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../data/file_repository.dart';
import '../../web_share/network_address.dart';
import '../../web_share/web_share_service.dart';
import '../crypto/crypto_box.dart';
import '../crypto/random_bytes.dart';
import '../identity/device_id.dart';
import '../mesh/contact_store.dart';
import '../mesh/mesh_router.dart';
import '../protocol/packet.dart';
import '../protocol/packet_codec.dart';
import 'file_transfer_service.dart';
import 'http_file_codec.dart';

/// Coordinates the Wi-Fi HTTP file transfer path (F6): serves a sealed
/// ciphertext blob over HTTP, sends the mesh offer signal, handles
/// ack/nack/timeout, and falls back to BLE when needed.
///
/// ## Sender flow
///
/// 1. Seal the plaintext via `FileTransferService.sealFile()`.
/// 2. Start an ephemeral HTTP server via `WebShareService.serveOneBlob()`.
/// 3. Send `fileHttpOffer` over the mesh.
/// 4. Wait for `fileHttpAck`/`fileHttpNack` (bounded by [ackWaitTimeout]).
/// 5. On ack → done. On nack/timeout → stop server, fall back to BLE.
///
/// ## Receiver flow
///
/// 1. On `fileHttpOffer`: attempt HTTP GET the sealed blob (bounded by
///    [fetchTimeout]).
/// 2. On success: decrypt via `FileTransferService.ingestSealedBlob()`,
///    verify SHA-256, send `fileHttpAck`.
/// 3. On failure: send `fileHttpNack`, the sender falls back to BLE.
class HttpFileTransfer {
  final MeshRouter router;
  final FileTransferService fileTransfer;
  final WebShareService webShare;
  final NetworkAddressProvider networkAddress;
  final ContactStore contacts;

  /// How long the sender waits for a `fileHttpAck`/`fileHttpNack` before
  /// falling back to BLE.
  final Duration ackWaitTimeout;

  /// How long the receiver waits for the HTTP GET to complete.
  final Duration fetchTimeout;

  /// Injectable HTTP client for testing.
  final http.Client? httpClient;

  /// Upper bound on a received file's declared/actual size. An offer whose
  /// `plaintextSize` — or whose fetched blob — exceeds this is rejected before
  /// it can exhaust memory. Mirrors `FileTransferService.maxIncomingFileBytes`.
  final int maxBlobBytes;

  /// Wall-clock seconds source for the offer's packet timestamp (so the
  /// receiver's `CryptoBox.aadFor` reproduces the same AAD). Injectable for
  /// tests; defaults to the real clock.
  final int Function() _clock;

  StreamSubscription<Packet>? _sub;
  final Map<String, _PendingOffer> _pendingOffers = {};

  /// True while a Wi-Fi transfer is in flight. The ephemeral [WebShareService]
  /// is a single shared server, so only one send may use it at a time; a
  /// concurrent send falls back to BLE instead of stomping the active one.
  bool _wifiInFlight = false;

  HttpFileTransfer({
    required this.router,
    required this.fileTransfer,
    required this.webShare,
    required this.networkAddress,
    required this.contacts,
    this.ackWaitTimeout = const Duration(seconds: 10),
    this.fetchTimeout = const Duration(seconds: 8),
    this.httpClient,
    this.maxBlobBytes = 64 * 1024 * 1024,
    int Function()? clock,
  }) : _clock = clock ?? _wallClockSeconds;

  static int _wallClockSeconds() =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Future<void> start() async {
    _sub = router.delivered.listen((p) {
      unawaited(_onDelivered(p));
    });
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    // Tear down our ephemeral blob server if we still have one up (an in-flight
    // send or a pending offer). Gated: [webShare] is shared with the public
    // web-share feature, so we must never stop it when we have nothing served.
    if (_wifiInFlight || _pendingOffers.isNotEmpty) {
      await webShare.stop();
    }
    for (final pending in _pendingOffers.values) {
      if (!pending.completer.isCompleted) {
        pending.completer.complete(null);
      }
    }
    _pendingOffers.clear();
  }

  /// Attempts to send [bytes] as a file via the Wi-Fi HTTP path.
  ///
  /// Returns the sealed file's `fileId` on success (ack received), or `null`
  /// if the caller should fall back to BLE (nack, timeout, no IP, or any
  /// error). The caller is responsible for calling
  /// `fileTransfer.sendFile()` on `null`.
  ///
  /// Only one Wi-Fi transfer runs at a time (see [_wifiInFlight]): a
  /// concurrent call returns `null` immediately, falling back to BLE.
  Future<Uint8List?> trySendViaWifi({
    required DeviceId to,
    required String name,
    required String mime,
    required Uint8List bytes,
    required bool viewOnce,
  }) async {
    if (_wifiInFlight) return null;
    _wifiInFlight = true;
    try {
      return await _doSendViaWifi(
        to: to, name: name, mime: mime, bytes: bytes, viewOnce: viewOnce);
    } finally {
      _wifiInFlight = false;
    }
  }

  Future<Uint8List?> _doSendViaWifi({
    required DeviceId to,
    required String name,
    required String mime,
    required Uint8List bytes,
    required bool viewOnce,
  }) async {
    final address = await networkAddress.currentIpv4();
    if (address == null) return null;

    final recipientX25519 = contacts.x25519For(to);
    if (recipientX25519 == null) return null;

    final SealedFile sealed;
    try {
      sealed = await fileTransfer.sealFile(to: to, bytes: bytes);
    } catch (e) {
      return null;
    }

    final (:token, :port) = await webShare.serveOneBlob(
      blob: sealed.sealed,
      ttl: ackWaitTimeout + const Duration(seconds: 5),
    );

    final offer = FileHttpOffer(
      fileId: sealed.fileId,
      port: port,
      plaintextSize: sealed.plaintextSize,
      // Zero the sha for view-once, mirroring the BLE path (`_sendOffer`): a
      // view-once file's plaintext hash must not travel on the wire. The
      // receiver skips sha verification when it is zeroed.
      sha256: viewOnce ? Uint8List(32) : sealed.sha256,
      viewOnce: viewOnce,
      ip: address.ip,
      name: name,
      mime: mime,
      token: Uint8List.fromList(token.codeUnits),
    );

    final completer = Completer<Uint8List?>();
    _pendingOffers[FileRepository.hexOf(sealed.fileId)] = _PendingOffer(
      fileId: sealed.fileId,
      completer: completer,
      webShare: webShare,
    );

    // Encrypt the offer end-to-end (token/ip/port must not travel in the
    // clear, or a LAN sniffer could fetch the single-download blob first and
    // grief the transfer). Seal the encoded offer for the recipient exactly
    // like a DM (ChatService.sendDm): a fresh messageId+timestamp bind the
    // CryptoBox AAD, and the SAME pair rides the packet so the receiver's
    // `CryptoBox.aadFor(p)` reproduces it. The blob itself was already sealed.
    final mid = randomBytes(8);
    final ts = _clock();
    final aad = CryptoBox.aad(
      messageId: mid,
      senderId: await fileTransfer.identity.deviceId,
      recipientId: to,
      timestamp: ts,
    );
    final sealedOffer = await fileTransfer.crypto.encryptFor(
      recipientX25519PublicKey: recipientX25519,
      plaintext: encodeHttpOffer(offer),
      aad: aad,
    );

    try {
      await router.sendPacket(
        type: PacketType.fileHttpOffer,
        recipient: to,
        payload: sealedOffer,
        flags: PacketFlags.encrypted,
        messageId: mid,
        timestamp: ts,
      );
    } catch (e) {
      _pendingOffers.remove(FileRepository.hexOf(sealed.fileId));
      await webShare.stop();
      return null;
    }

    final result = await completer.future.timeout(
      ackWaitTimeout,
      onTimeout: () async {
        _pendingOffers.remove(FileRepository.hexOf(sealed.fileId));
        await webShare.stop();
        return null;
      },
    );

    return result;
  }

  Future<void> _onDelivered(Packet p) async {
    try {
      switch (p.type) {
        case PacketType.fileHttpOffer:
          await _onOffer(p);
          break;
        case PacketType.fileHttpAck:
          await _onAck(p);
          break;
        case PacketType.fileHttpNack:
          await _onNack(p);
          break;
        default:
          break;
      }
    } catch (e, st) {
      developer.log(
        'HttpFileTransfer: error handling delivered packet: $e',
        name: 'HttpFileTransfer',
        error: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _onOffer(Packet p) async {
    // The offer is end-to-end encrypted (see `_doSendViaWifi`): decrypt with
    // our X25519 key, binding the AAD to the packet envelope. An offer we
    // cannot decrypt (not for us / tampered / unknown key) is silently
    // dropped — we cannot even NACK it (no plaintext senderId/fileId to act
    // on, and the mesh already dropped forged/unverified senders).
    final Uint8List decoded;
    try {
      decoded = await fileTransfer.crypto.decrypt(
        myX25519KeyPair: fileTransfer.identity.x25519KeyPair,
        box: p.payload,
        aad: CryptoBox.aadFor(p),
      );
    } catch (e) {
      developer.log(
        'HttpFileTransfer: offer decrypt failed, dropping',
        name: 'HttpFileTransfer',
      );
      return;
    }

    final FileHttpOffer offer;
    try {
      offer = decodeHttpOffer(decoded);
    } on PacketFormatException {
      return;
    }

    final hexId = FileRepository.hexOf(offer.fileId);

    // Reject an oversize offer before fetching (bounds memory; a malicious
    // contact can't make us download or hold a huge blob).
    if (offer.plaintextSize > maxBlobBytes) {
      developer.log(
        'HttpFileTransfer: offer $hexId exceeds maxBlobBytes '
        '(${offer.plaintextSize} > $maxBlobBytes), rejecting',
        name: 'HttpFileTransfer',
      );
      await _sendNack(p.senderId, offer.fileId, FileHttpNackReason.rejected);
      return;
    }

    final url = Uri.parse('http://${offer.ip}:${offer.port}/b/'
        '${String.fromCharCodes(offer.token)}');

    final client = httpClient ?? http.Client();
    final bool ownedClient = httpClient == null;

    Uint8List? blob;
    try {
      final response = await client
          .get(url)
          .timeout(fetchTimeout);
      if (response.statusCode == 200) {
        blob = Uint8List.fromList(response.bodyBytes);
      }
    } catch (e) {
      developer.log(
        'HttpFileTransfer: fetch failed for $hexId: $e',
        name: 'HttpFileTransfer',
      );
    } finally {
      if (ownedClient) client.close();
    }

    if (blob == null) {
      await _sendNack(p.senderId, offer.fileId, FileHttpNackReason.fetchFailed);
      return;
    }

    // A sender that under-declared its size in the offer can't slip a huge
    // blob past the pre-fetch check — bound the fetched bytes too.
    if (blob.length > maxBlobBytes) {
      developer.log(
        'HttpFileTransfer: fetched blob for $hexId exceeds maxBlobBytes '
        '(${blob.length} > $maxBlobBytes), rejecting',
        name: 'HttpFileTransfer',
      );
      await _sendNack(p.senderId, offer.fileId, FileHttpNackReason.rejected);
      return;
    }

    // The plaintext SHA-256 is verified AFTER decrypt (inside
    // `ingestSealedBlob`, mirroring the BLE path) — it can't be checked here
    // against the still-sealed ciphertext. `offer.sha256` is the sender's
    // declared plaintext hash (zeroed for view-once); a mismatch throws and
    // we NACK below.
    try {
      await fileTransfer.ingestSealedBlob(
        fileId: offer.fileId,
        from: p.senderId,
        name: offer.name,
        mime: offer.mime,
        sealed: blob,
        viewOnce: offer.viewOnce,
        expectedSha256: offer.sha256,
      );
    } catch (e) {
      developer.log(
        'HttpFileTransfer: ingest failed for $hexId: $e',
        name: 'HttpFileTransfer',
      );
      await _sendNack(
          p.senderId, offer.fileId, FileHttpNackReason.decryptFailed);
      return;
    }

    await router.sendPacket(
      type: PacketType.fileHttpAck,
      recipient: p.senderId,
      payload: encodeHttpAck(FileHttpAck(offer.fileId)),
    );
  }

  Future<void> _onAck(Packet p) async {
    final FileHttpAck ack;
    try {
      ack = decodeHttpAck(p.payload);
    } on PacketFormatException {
      return;
    }
    final hexId = FileRepository.hexOf(ack.fileId);
    final pending = _pendingOffers.remove(hexId);
    if (pending == null) return;
    if (pending.completer.isCompleted) return;
    await webShare.stop();
    pending.completer.complete(pending.fileId);
  }

  Future<void> _onNack(Packet p) async {
    final FileHttpNack nack;
    try {
      nack = decodeHttpNack(p.payload);
    } on PacketFormatException {
      return;
    }
    final hexId = FileRepository.hexOf(nack.fileId);
    final pending = _pendingOffers.remove(hexId);
    if (pending == null) return;
    if (pending.completer.isCompleted) return;
    await webShare.stop();
    pending.completer.complete(null);
  }

  Future<void> _sendNack(
    DeviceId to,
    Uint8List fileId,
    int reason,
  ) async {
    try {
      await router.sendPacket(
        type: PacketType.fileHttpNack,
        recipient: to,
        payload: encodeHttpNack(FileHttpNack(fileId: fileId, reason: reason)),
      );
    } catch (e) {
      developer.log(
        'HttpFileTransfer: failed to send nack: $e',
        name: 'HttpFileTransfer',
      );
    }
  }

}

class _PendingOffer {
  final Uint8List fileId;
  final Completer<Uint8List?> completer;
  final WebShareService webShare;

  _PendingOffer({
    required this.fileId,
    required this.completer,
    required this.webShare,
  });
}
