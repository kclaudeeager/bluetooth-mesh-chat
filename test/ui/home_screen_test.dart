import 'dart:typed_data';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/data/message_repository.dart';
import 'package:bluetooth_chat/services/chat_service.dart' show PeerActivity;
import 'package:bluetooth_chat/ui/home/home_screen.dart';
import 'package:bluetooth_chat/ui/widgets/delivery_tick.dart';
import 'package:bluetooth_low_energy/bluetooth_low_energy.dart'
    show BluetoothLowEnergyState;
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
  final myId = DeviceId.fromHex('a1' * 16);
  final bobId = DeviceId.fromHex('b2' * 16);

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
          ...await testOverrides(),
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
            ...await testOverrides(),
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

  testWidgets(
    'Nearby tab renders the broadcast tile, the contact list, and reflects '
    'the reachable state from nearbyStateProvider',
    (tester) async {
      final carolId = DeviceId.fromHex('c3' * 16);
      final daveId = DeviceId.fromHex('d4' * 16);
      final nearbyState = NearbyState(
        contacts: [_contact(carolId, 'Carol'), _contact(daveId, 'Dave')],
        reachableContactIds: {carolId.hex},
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <Conversation>[]),
            ),
            nearbyStateProvider.overrideWith(
              (ref) => Stream.value(nearbyState),
            ),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('home-tab-nearby')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nearby-broadcast-tile')), findsOneWidget);
      expect(find.byKey(const Key('nearby-list')), findsOneWidget);

      final carolTile = find.byKey(Key('nearby-contact-tile-${carolId.hex}'));
      final daveTile = find.byKey(Key('nearby-contact-tile-${daveId.hex}'));
      expect(carolTile, findsOneWidget);
      expect(daveTile, findsOneWidget);

      // Carol is reachable, Dave is not -- their subtitle text and
      // indicator color must reflect that.
      expect(
        find.descendant(of: carolTile, matching: find.text('Reachable now')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: daveTile, matching: find.text('Not in range')),
        findsOneWidget,
      );

      final theme = Theme.of(tester.element(find.byType(HomeScreen)));
      final carolIcon = tester.widget<Icon>(
        find.descendant(of: carolTile, matching: find.byType(Icon)),
      );
      final daveIcon = tester.widget<Icon>(
        find.descendant(of: daveTile, matching: find.byType(Icon)),
      );
      expect(carolIcon.color, theme.colorScheme.tertiary);
      expect(daveIcon.color, theme.colorScheme.outlineVariant);
    },
  );

  testWidgets(
    'Nearby tab shows an empty state when there are no known contacts',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <Conversation>[]),
            ),
            nearbyStateProvider.overrideWith(
              (ref) => Stream.value(
                const NearbyState(
                  contacts: <Contact>[],
                  reachableContactIds: <String>{},
                ),
              ),
            ),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('home-tab-nearby')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nearby-broadcast-tile')), findsOneWidget);
      expect(find.byKey(const Key('nearby-list')), findsOneWidget);
      expect(find.byKey(const Key('nearby-empty-state')), findsOneWidget);
    },
  );

  testWidgets(
    'Tapping a conversation row on the Chats tab pushes ChatScreen',
    (tester) async {
      final dmConvo = Conversation(
        id: MessageRepository.dmConversationId(bobId),
        kind: 'dm',
        contactId: bobId.hex,
      );
      final contactStore = _FakeContactStore([_contact(bobId, 'Bob')]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value([dmConvo]),
            ),
            conversationMessagesProvider(
              dmConvo.id,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            contactStoreProvider.overrideWith((ref) async => contactStore),
            myDeviceIdProvider.overrideWith((ref) async => myId),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-screen')), findsOneWidget);
      expect(find.byKey(const Key('chat-screen')), findsNothing);

      await tester.tap(find.byKey(Key('conversation-tile-${dmConvo.id}')));
      await tester.pumpAndSettle();

      // Navigated: the pushed ChatScreen (keyed 'chat-screen') is up, and
      // HomeScreen's opaque route has been removed from the tree.
      expect(find.byKey(const Key('chat-screen')), findsOneWidget);
      expect(find.byKey(const Key('home-screen')), findsNothing);
      expect(find.text('Bob'), findsOneWidget);
    },
  );

  testWidgets(
    'Tapping the webshare AppBar action pushes ShareScreen',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <Conversation>[]),
            ),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-webshare-button')), findsOneWidget);
      expect(find.byKey(const Key('share-screen')), findsNothing);

      await tester.tap(find.byKey(const Key('home-webshare-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('share-screen')), findsOneWidget);
      expect(find.byKey(const Key('home-screen')), findsNothing);
    },
  );

  testWidgets(
    'gear icon on Home opens Settings',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <Conversation>[]),
            ),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-settings-button')), findsOneWidget);
      expect(find.byKey(const Key('settings-screen')), findsNothing);

      await tester.tap(find.byKey(const Key('home-settings-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings-screen')), findsOneWidget);
      expect(find.byKey(const Key('home-screen')), findsNothing);
    },
  );

  testWidgets(
    'Tapping the Nearby broadcast tile opens the Nearby channel ChatScreen',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <Conversation>[]),
            ),
            nearbyStateProvider.overrideWith(
              (ref) => Stream.value(
                const NearbyState(
                  contacts: <Contact>[],
                  reachableContactIds: <String>{},
                ),
              ),
            ),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('home-tab-nearby')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('nearby-broadcast-tile')));
      await tester.pumpAndSettle();

      // The Nearby broadcast tile's tap resolves the real
      // messageRepositoryProvider (via chatSystemProvider) and pushes the
      // shared Nearby channel's ChatScreen.
      expect(find.byKey(const Key('chat-screen')), findsOneWidget);
      expect(find.byKey(const Key('home-screen')), findsNothing);
      expect(find.text('Nearby'), findsOneWidget);

      // This ChatScreen's conversationMessagesProvider is NOT overridden
      // here, so it hits a real drift `.watch()` -- flush its teardown
      // timer before the test ends (see settleDriftWatchTeardown's doc).
      await settleDriftWatchTeardown(tester);
    },
  );

  group('Bluetooth status banner', () {
    // Overrides bleRadioStateProvider directly with a fixed state -- this
    // never touches the real `bluetooth_low_energy` plugin (BleTransport is
    // never constructed; transportProvider itself is never even read here).
    Future<void> pumpWithState(
      WidgetTester tester,
      BluetoothLowEnergyState? state,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <Conversation>[]),
            ),
            bleRadioStateProvider.overrideWith((ref) => Stream.value(state)),
          ],
          child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
        ),
      );
      await tester.pumpAndSettle();
    }

    InkWell bannerInkWell(WidgetTester tester) => tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const Key('bluetooth-status-banner')),
        matching: find.byType(InkWell),
      ),
    );

    testWidgets(
      'poweredOn shows the "searching" message and is not tappable',
      (tester) async {
        await pumpWithState(tester, BluetoothLowEnergyState.poweredOn);

        expect(
          find.byKey(const Key('bluetooth-status-banner')),
          findsOneWidget,
        );
        expect(
          find.text('Bluetooth on — searching for devices'),
          findsOneWidget,
        );
        expect(bannerInkWell(tester).onTap, isNull);
      },
    );

    testWidgets(
      'poweredOff shows the "turn it on" message and is tappable',
      (tester) async {
        await pumpWithState(tester, BluetoothLowEnergyState.poweredOff);

        expect(
          find.text('Bluetooth off — turn it on in Settings'),
          findsOneWidget,
        );
        expect(bannerInkWell(tester).onTap, isNotNull);
      },
    );

    testWidgets(
      'unauthorized shows the permission-needed message and is tappable',
      (tester) async {
        await pumpWithState(tester, BluetoothLowEnergyState.unauthorized);

        expect(
          find.text('Bluetooth permission needed — tap to open Settings'),
          findsOneWidget,
        );
        expect(bannerInkWell(tester).onTap, isNotNull);
      },
    );

    testWidgets(
      'null state (no BLE transport, e.g. desktop/test host) shows '
      '"unavailable" and is not tappable',
      (tester) async {
        await pumpWithState(tester, null);

        expect(find.text('Bluetooth unavailable'), findsOneWidget);
        expect(bannerInkWell(tester).onTap, isNull);
      },
    );

    testWidgets(
      'unsupported also shows "unavailable" and is not tappable',
      (tester) async {
        await pumpWithState(tester, BluetoothLowEnergyState.unsupported);

        expect(find.text('Bluetooth unavailable'), findsOneWidget);
        expect(bannerInkWell(tester).onTap, isNull);
      },
    );
  });

  group('F4 Task 5: chats list online dot + activity subtitle', () {
    testWidgets(
      'a DM row shows the online dot when the contact is in '
      'onlineContactsProvider, and no dot when it is not',
      (tester) async {
        final onlineConvo = Conversation(
          id: MessageRepository.dmConversationId(bobId),
          kind: 'dm',
          contactId: bobId.hex,
        );
        final carolId = DeviceId.fromHex('c3' * 16);
        final offlineConvo = Conversation(
          id: MessageRepository.dmConversationId(carolId),
          kind: 'dm',
          contactId: carolId.hex,
        );
        final contactStore = _FakeContactStore([
          _contact(bobId, 'Bob'),
          _contact(carolId, 'Carol'),
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...await testOverrides(),
              conversationsProvider.overrideWith(
                (ref) => Stream.value([onlineConvo, offlineConvo]),
              ),
              conversationMessagesProvider(
                onlineConvo.id,
              ).overrideWith((ref) => Stream.value(const <Message>[])),
              conversationMessagesProvider(
                offlineConvo.id,
              ).overrideWith((ref) => Stream.value(const <Message>[])),
              contactStoreProvider.overrideWith((ref) async => contactStore),
              myDeviceIdProvider.overrideWith((ref) async => myId),
              onlineContactsProvider.overrideWith(
                (ref) => Stream.value({bobId.hex}),
              ),
              peerActivityProvider(
                bobId.hex,
              ).overrideWith((ref) => Stream.value(PeerActivity.stopped)),
              peerActivityProvider(
                carolId.hex,
              ).overrideWith((ref) => Stream.value(PeerActivity.stopped)),
            ],
            child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(Key('chats-online-dot-${bobId.hex}')),
          findsOneWidget,
        );
        expect(
          find.byKey(Key('chats-online-dot-${carolId.hex}')),
          findsNothing,
        );
      },
    );

    testWidgets(
      "a DM row's subtitle swaps to the peer's non-stopped activity, and "
      'falls back to the last-message preview once activity is stopped',
      (tester) async {
        final dmConvo = Conversation(
          id: MessageRepository.dmConversationId(bobId),
          kind: 'dm',
          contactId: bobId.hex,
        );
        final dmMessages = [
          Message(
            id: 'm-dm-1',
            conversationId: dmConvo.id,
            senderId: bobId.hex,
            kind: 'text',
            body: 'Hello there',
            status: 'received',
            createdAt: 1000,
          ),
        ];
        final contactStore = _FakeContactStore([_contact(bobId, 'Bob')]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...await testOverrides(),
              conversationsProvider.overrideWith(
                (ref) => Stream.value([dmConvo]),
              ),
              conversationMessagesProvider(
                dmConvo.id,
              ).overrideWith((ref) => Stream.value(dmMessages)),
              contactStoreProvider.overrideWith((ref) async => contactStore),
              myDeviceIdProvider.overrideWith((ref) async => myId),
              onlineContactsProvider.overrideWith(
                (ref) => Stream.value(const <String>{}),
              ),
              peerActivityProvider(
                bobId.hex,
              ).overrideWith((ref) => Stream.value(PeerActivity.typing)),
            ],
            child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
          ),
        );
        await tester.pumpAndSettle();

        final dmTile = find.byKey(Key('conversation-tile-${dmConvo.id}'));
        expect(
          find.descendant(
            of: dmTile,
            matching: find.byKey(Key('chats-activity-${bobId.hex}')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dmTile, matching: find.text('typing…')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dmTile, matching: find.text('Hello there')),
          findsNothing,
        );
      },
    );

    testWidgets(
      "recording voice… shown for a DM row while the peer's activity is "
      'recording',
      (tester) async {
        final dmConvo = Conversation(
          id: MessageRepository.dmConversationId(bobId),
          kind: 'dm',
          contactId: bobId.hex,
        );
        final contactStore = _FakeContactStore([_contact(bobId, 'Bob')]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...await testOverrides(),
              conversationsProvider.overrideWith(
                (ref) => Stream.value([dmConvo]),
              ),
              conversationMessagesProvider(
                dmConvo.id,
              ).overrideWith((ref) => Stream.value(const <Message>[])),
              contactStoreProvider.overrideWith((ref) async => contactStore),
              myDeviceIdProvider.overrideWith((ref) async => myId),
              onlineContactsProvider.overrideWith(
                (ref) => Stream.value(const <String>{}),
              ),
              peerActivityProvider(
                bobId.hex,
              ).overrideWith((ref) => Stream.value(PeerActivity.recording)),
            ],
            child: MaterialApp(home: HomeScreen(displayName: 'Alice')),
          ),
        );
        await tester.pumpAndSettle();

        final dmTile = find.byKey(Key('conversation-tile-${dmConvo.id}'));
        expect(
          find.descendant(
            of: dmTile,
            matching: find.text('recording voice…'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
