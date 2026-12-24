class NetworkAddress {
  final String address, name, kind;
  final bool hasGateway, virtual;
  const NetworkAddress({
    required this.address,
    required this.name,
    this.kind = 'network',
    this.hasGateway = false,
    this.virtual = false,
  });

  factory NetworkAddress.fromMap(Map<dynamic, dynamic> value) => NetworkAddress(
    address: value['address'] as String,
    name: value['name'] as String? ?? 'Network',
    kind: value['kind'] as String? ?? 'network',
    hasGateway: value['gateway'] == true,
    virtual: value['virtual'] == true,
  );
  int get priority =>
      (virtual ? 100 : 0) +
      (hasGateway ? 0 : 20) +
      (kind == 'wifi'
          ? 0
          : kind == 'ethernet'
          ? 1
          : 5);
  String get label => '$name${virtual ? ' · virtual' : ''} · $address';

  static List<NetworkAddress> ordered(Iterable<NetworkAddress> values) {
    final seen = <String>{};
    final result = values
        .where(
          (v) =>
              !v.address.startsWith('127.') &&
              !v.address.startsWith('169.254.') &&
              v.address != '0.0.0.0' &&
              seen.add(v.address),
        )
        .toList();
    result.sort((a, b) {
      final rank = a.priority.compareTo(b.priority);
      return rank != 0 ? rank : a.label.compareTo(b.label);
    });
    return result;
  }
}
