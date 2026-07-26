import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../data/file_repository.dart';
import '../../web_share/network_address.dart';
import '../../web_share/web_share_service.dart';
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
  });

  Future<void> start() async {
    _sub = router.delivered.listen((p) {
      unawaited(_onDelivered(p));
    });
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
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

    try {
      await router.sendPacket(
        type: PacketType.fileHttpOffer,
        recipient: to,
        payload: encodeHttpOffer(offer),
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
    final FileHttpOffer offer;
    try {
      offer = decodeHttpOffer(p.payload);
    } on PacketFormatException {
      return;
    }

    final hexId = FileRepository.hexOf(offer.fileId);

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
