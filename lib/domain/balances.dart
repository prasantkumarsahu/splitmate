import 'models.dart';

/// Net balance per member in paise. Positive: the group owes them.
/// Negative: they owe the group.
Map<String, int> netBalances(GroupData g) {
  final net = <String, int>{for (final m in g.members) m.id: 0};
  for (final e in g.expenses) {
    net[e.payerId] = (net[e.payerId] ?? 0) + e.amount;
    e.shares.forEach((id, share) => net[id] = (net[id] ?? 0) - share);
  }
  for (final p in g.payments) {
    net[p.fromId] = (net[p.fromId] ?? 0) + p.amount;
    net[p.toId] = (net[p.toId] ?? 0) - p.amount;
  }
  return net;
}

class Transfer {
  final String fromId;
  final String toId;
  final int amount;
  const Transfer(this.fromId, this.toId, this.amount);

  @override
  bool operator ==(Object other) =>
      other is Transfer &&
      other.fromId == fromId &&
      other.toId == toId &&
      other.amount == amount;

  @override
  int get hashCode => Object.hash(fromId, toId, amount);

  @override
  String toString() => '$fromId -> $toId: $amount';
}

/// Fewest-ish payments that settle everyone: repeatedly match the person
/// who owes the most with the person who is owed the most.
List<Transfer> simplifyDebts(Map<String, int> net) {
  final debtors = <MapEntry<String, int>>[];
  final creditors = <MapEntry<String, int>>[];
  net.forEach((id, v) {
    if (v < 0) debtors.add(MapEntry(id, -v));
    if (v > 0) creditors.add(MapEntry(id, v));
  });
  int byAmountThenId(MapEntry<String, int> a, MapEntry<String, int> b) {
    final c = b.value.compareTo(a.value);
    return c != 0 ? c : a.key.compareTo(b.key);
  }

  final out = <Transfer>[];
  while (debtors.isNotEmpty && creditors.isNotEmpty) {
    debtors.sort(byAmountThenId);
    creditors.sort(byAmountThenId);
    final d = debtors.first;
    final c = creditors.first;
    final amt = d.value < c.value ? d.value : c.value;
    out.add(Transfer(d.key, c.key, amt));
    debtors.removeAt(0);
    creditors.removeAt(0);
    if (d.value > amt) debtors.add(MapEntry(d.key, d.value - amt));
    if (c.value > amt) creditors.add(MapEntry(c.key, c.value - amt));
  }
  return out;
}
