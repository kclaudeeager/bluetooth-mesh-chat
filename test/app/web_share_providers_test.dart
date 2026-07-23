import 'dart:io';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/web_share/network_address.dart';
import 'package:bluetooth_chat/web_share/share_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test(
    'networkAddressProvider resolves via the overridden FakeNetworkAddressProvider',
    () async {
      final fake = FakeNetworkAddressProvider(
        const NetworkAddress(ip: '10.0.0.5', kind: NetworkKind.wifi),
      );
      final container = ProviderContainer(
        overrides: [networkAddressProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final provider = container.read(networkAddressProvider);
      final address = await provider.currentIpv4();

      expect(address, const NetworkAddress(ip: '10.0.0.5', kind: NetworkKind.wifi));
    },
  );

  test(
    'webShareServiceProvider yields a working WebShareService, and disposing '
    'the container stops its server',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final service = container.read(webShareServiceProvider);
      final bytes = List<int>.generate(32, (i) => i);
      final session = await service.start(
        host: InternetAddress.loopbackIPv4.address,
        files: [
          ShareFile(
            name: 'via-provider.bin',
            mime: 'application/octet-stream',
            size: bytes.length,
            readBytes: () async => bytes,
          ),
        ],
        portPicker: () => 0,
        tokenGen: () => 'provider-token',
      );

      final client = http.Client();
      final response = await client.get(session.urlFor(0));
      expect(response.statusCode, 200);
      expect(response.bodyBytes, equals(bytes));
      client.close();

      container.dispose();

      // The provider's ref.onDispose stopped the service, which closes the
      // server -- a follow-up request to the same (now-unbound) port must
      // fail to connect, not succeed.
      final retryClient = http.Client();
      await expectLater(
        retryClient.get(session.urlFor(0)),
        throwsA(isA<Object>()),
      );
      retryClient.close();
    },
  );
}
