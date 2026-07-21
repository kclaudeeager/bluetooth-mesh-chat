import 'dart:typed_data';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/data/message_repository.dart';
import 'package:bluetooth_chat/ui/home/home_screen.dart';
import 'package:bluetooth_chat/ui/widgets/delivery_tick.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_harness.dart';

/// Minimal [ContactStore] fake: a fixed set of [Contact]s, seeded directly
/// (no `AnnouncePayload`/crypto involved) -- just enough for
/// `HomeScreen`'s Chats tab to resolve a DM's `contactId` to a display
/// name.
class _FakeContactStore implements ContactStore {
  _FakeContactStore(List<Contact> contacts)
    : _byHex = {for (final c in contacts) c.id.hex: c};

  final Map<String, Contact> _byHex;

  @override
  void upsertFromAnnounce(DeviceId id, AnnouncePayload payload) {}
  @override
  Contact? byId(DeviceId id) => _byHex[id.hex];
  @override
  Uint8List? ed25519For(DeviceId id) => _byHex[id.hex]?.ed25519PublicKey;
  @override
  Uint8List? x25519For(DeviceId id) => _byHex[id.hex]?.x25519PublicKey;
  @override
  DateTime? lastSeen(DeviceId id) => _byHex[id.hex]?.lastSeenAt;
  @override
  List<Contact> get all => List.unmodifiable(_byHex.values);
}

Contact _contact(DeviceId id, String displayName) => Contact(
  id: id,
  ed25519PublicKey: Uint8List(32),
  x25519PublicKey: Uint8List(32),
  displayName: displayName,
  lastSeenAt: DateTime.now(),
);

void main() {
  final myId = DeviceId.fromHex('a1' * 8);
  final bobId = DeviceId.fromHex('b2' * 8);

  testWidgets('Chats tab renders each conversation with the resolved name, a '
      'last-message preview, and a delivery tick only on MY last message', (
    tester,
  ) async {
    final dmConvo = Conversation(
      id: MessageRepository.dmConversationId(bobId),
      kind: 'dm',
      contactId: bobId.hex,
    );
    final nearbyConvo = const Conversation(
      id: MessageRepository.nearbyConversationId,
      kind: 'nearby',
      contactId: null,
    );

    // DM: my own last message, status 'delivered' -> should show the
    // delivered tick.
    final dmMessages = [
      Message(
        id: 'm-dm-1',
        conversationId: dmConvo.id,
        senderId: myId.hex,
        kind: 'text',
        body: 'Hello there',
        status: 'delivered',
        createdAt: 1000,
      ),
    ];
    // Nearby: someone else's last message -> should show NO tick (only
    // MY outgoing messages get one).
    final nearbyMessages = [
      Message(
        id: 'm-nearby-1',
        conversationId: nearbyConvo.id,
        senderId: bobId.hex,
        kind: 'text',
        body: 'Hi all',
        status: 'received',
        createdAt: 2000,
      ),
    ];

    final contactStore = _FakeContactStore([_contact(bobId, 'Bob')]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...testOverrides(),
          conversationsProvider.overrideWith(
            (ref) => Stream.value([dmConvo, nearbyConvo]),
          ),
          conversationMessagesProvider(
            dmConvo.id,
          ).overrideWith((ref) => Stream.value(dmMessages)),
          conversationMessagesProvider(
            nearbyConvo.id,
          ).overrideWith((ref) => Stream.value(nearbyMessages)),
          contactStoreProvider.overrideWith((ref) async => contactStore),
          myDeviceIdProvider.overrideWith((ref) async => myId),
        ],
        child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
      ),
    );
    await tester.pumpAndSettle();

    final dmTile = find.byKey(Key('conversation-tile-${dmConvo.id}'));
    final nearbyTile = find.byKey(Key('conversation-tile-${nearbyConvo.id}'));
    expect(dmTile, findsOneWidget);
    expect(nearbyTile, findsOneWidget);

    // The DM row shows the resolved contact name and last-message
    // preview.
    expect(
      find.descendant(of: dmTile, matching: find.text('Bob')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dmTile, matching: find.text('Hello there')),
      findsOneWidget,
    );
    // My last message in this conversation is 'delivered' -> a delivered
    // tick shows on the row.
    expect(
      find.descendant(
        of: dmTile,
        matching: find.byKey(const Key('delivery-tick-delivered')),
      ),
      findsOneWidget,
    );

    // The Nearby conversation row shows its fixed title and preview.
    expect(
      find.descendant(of: nearbyTile, matching: find.text('Hi all')),
      findsOneWidget,
    );
    // Last message there is NOT mine -> no delivery tick on that row.
    expect(
      find.descendant(of: nearbyTile, matching: find.byType(DeliveryTick)),
      findsNothing,
    );
  });

  testWidgets(
    'Chats tab shows an empty state when there are no conversations',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <Conversation>[]),
            ),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chats-empty-state')), findsOneWidget);
      expect(find.text('No chats yet'), findsOneWidget);
      expect(find.byKey(const Key('chats-list')), findsNothing);
    },
  );
}
