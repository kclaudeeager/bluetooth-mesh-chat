import 'package:network_info_plus/network_info_plus.dart';

/// Coarse classification of a local IPv4 address a [WebShareService] might
/// bind to.
///
/// `network_info_plus` can only reliably report "on Wi-Fi, here's the IP" or
/// "not on Wi-Fi" -- it cannot, by itself, tell a regular Wi-Fi network apart
/// from the device's own personal hotspot. [wifi] is therefore used for both
/// today; [hotspot] and [other] are reserved for a future, more precise
/// provider (or a manual UI override) and are never returned by
/// [NetworkInfoPlusAddressProvider].
enum NetworkKind {
  /// A Wi-Fi (or, today, indistinguishably, hotspot) IPv4 address is present.
  wifi,

  /// Reserved: a future provider that CAN distinguish "my own hotspot is on"
  /// from plain Wi-Fi would report this.
  hotspot,

  /// Reserved: a future provider might report some other classified network
  /// (e.g. Ethernet) with this.
  other,

  /// No usable local IPv4 address was found.
  none,
}

/// A local IPv4 address plus its coarse [NetworkKind].
class NetworkAddress {
  final String ip;
  final NetworkKind kind;

  const NetworkAddress({required this.ip, required this.kind});

  @override
  bool operator ==(Object other) =>
      other is NetworkAddress && other.ip == ip && other.kind == kind;

  @override
  int get hashCode => Object.hash(ip, kind);

  @override
  String toString() => 'NetworkAddress(ip: $ip, kind: $kind)';
}

/// Resolves the device's current LAN/hotspot IPv4 address so a
/// `WebShareService` can bind its server to something another device can
/// actually reach -- injectable so tests and composition roots can substitute
/// [FakeNetworkAddressProvider] instead of touching real platform APIs.
abstract class NetworkAddressProvider {
  Future<NetworkAddress?> currentIpv4();
}

/// Real implementation over `package:network_info_plus`.
///
/// See [NetworkKind] for why every present IPv4 is classified [NetworkKind.wifi]
/// and an absent one is [NetworkKind.none] -- kept intentionally simple; the
/// UI is free to offer a manual "this is actually my hotspot" override later
/// without changing this provider's contract.
class NetworkInfoPlusAddressProvider implements NetworkAddressProvider {
  final NetworkInfo _networkInfo;

  NetworkInfoPlusAddressProvider([NetworkInfo? networkInfo])
      : _networkInfo = networkInfo ?? NetworkInfo();

  @override
  Future<NetworkAddress?> currentIpv4() async {
    final ip = await _networkInfo.getWifiIP();
    if (ip == null || ip.isEmpty) return null;
    return NetworkAddress(ip: ip, kind: NetworkKind.wifi);
  }
}

/// Scriptable [NetworkAddressProvider] for tests and composition-root
/// overrides: simply returns whatever [result] currently holds. Mutate
/// [result] between calls to script a sequence (e.g. `none` -> `wifi` across
/// a "Retry" tap in a widget test).
class FakeNetworkAddressProvider implements NetworkAddressProvider {
  NetworkAddress? result;

  FakeNetworkAddressProvider([this.result]);

  @override
  Future<NetworkAddress?> currentIpv4() async => result;
}
