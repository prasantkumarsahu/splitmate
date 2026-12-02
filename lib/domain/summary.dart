import 'models.dart';

class MonthSummary {
  final DateTime month; // first day of the month
  final int total;
  final Map<String, int> byCategory; // sorted biggest first
  final Map<String, int> paidBy; // memberId -> paid
  final Map<String, int> shareOf; // memberId -> their share (what they used)
  final int count;

  const MonthSummary({
    required this.month,
    required this.total,
    required this.byCategory,
    required this.paidBy,
    required this.shareOf,
    required this.count,
  });
}

/// One summary per month that has expenses, newest month first.
/// Settle-up payments are not spending, so they are left out.
List<MonthSummary> monthlySummaries(GroupData g) {
  final buckets = <DateTime, List<Expense>>{};
  for (final e in g.expenses) {
    final key = DateTime(e.date.year, e.date.month);
    buckets.putIfAbsent(key, () => []).add(e);
  }
  final months = buckets.keys.toList()..sort((a, b) => b.compareTo(a));
  return [for (final m in months) _summarize(m, buckets[m]!)];
}

MonthSummary _summarize(DateTime month, List<Expense> list) {
  final cat = <String, int>{};
  final paid = <String, int>{};
  final share = <String, int>{};
  var total = 0;
  for (final e in list) {
    total += e.amount;
    cat[e.category] = (cat[e.category] ?? 0) + e.amount;
    paid[e.payerId] = (paid[e.payerId] ?? 0) + e.amount;
    e.shares.forEach((id, s) => share[id] = (share[id] ?? 0) + s);
  }
  Map<String, int> sorted(Map<String, int> m) => Map.fromEntries(
    m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)),
  );
  return MonthSummary(
    month: month,
    total: total,
    byCategory: sorted(cat),
    paidBy: sorted(paid),
    shareOf: sorted(share),
    count: list.length,
  );
}
