import 'package:bluetooth_chat/web_share/network_address.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('FakeNetworkAddressProvider returns scripted values', () async {
    final fake = FakeNetworkAddressProvider(
      const NetworkAddress(ip: '192.168.1.5', kind: NetworkKind.wifi),
    );

    expect(
      await fake.currentIpv4(),
      const NetworkAddress(ip: '192.168.1.5', kind: NetworkKind.wifi),
    );

    fake.result = null;
    expect(await fake.currentIpv4(), isNull);

    fake.result = const NetworkAddress(
      ip: '172.20.10.1',
      kind: NetworkKind.hotspot,
    );
    expect(
      await fake.currentIpv4(),
      const NetworkAddress(ip: '172.20.10.1', kind: NetworkKind.hotspot),
    );
  });

  test('FakeNetworkAddressProvider defaults to null when unscripted', () async {
    final fake = FakeNetworkAddressProvider();
    expect(await fake.currentIpv4(), isNull);
  });

  test('NetworkAddress equality is value-based on ip and kind', () {
    const a = NetworkAddress(ip: '10.0.0.2', kind: NetworkKind.wifi);
    const b = NetworkAddress(ip: '10.0.0.2', kind: NetworkKind.wifi);
    const c = NetworkAddress(ip: '10.0.0.2', kind: NetworkKind.other);
    const d = NetworkAddress(ip: '10.0.0.3', kind: NetworkKind.wifi);

    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(c)));
    expect(a, isNot(equals(d)));
  });

  test('NetworkAddress exposes ip and kind fields', () {
    const address = NetworkAddress(ip: '10.0.0.5', kind: NetworkKind.none);
    expect(address.ip, '10.0.0.5');
    expect(address.kind, NetworkKind.none);
  });
}
