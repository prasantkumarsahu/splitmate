import 'package:flutter_test/flutter_test.dart';
import 'package:splitmate/domain/balances.dart';
import 'package:splitmate/domain/models.dart';
import 'package:splitmate/domain/split.dart';
import 'package:splitmate/domain/summary.dart';

int sum(Map<String, int> m) => m.values.fold(0, (a, b) => a + b);

void main() {
  group('computeSplit', () {
    test('equal split hands out leftover paise in order', () {
      final s = computeSplit(SplitType.equal, 10000, {'a': 0, 'b': 0, 'c': 0});
      expect(s, {'a': 3334, 'b': 3333, 'c': 3333});
      expect(sum(s), 10000);
    });

    test('exact split must add up', () {
      expect(computeSplit(SplitType.exact, 500, {'a': 200, 'b': 300}), {
        'a': 200,
        'b': 300,
      });
      expect(
        () => computeSplit(SplitType.exact, 500, {'a': 200, 'b': 200}),
        throwsA(isA<SplitError>()),
      );
    });

    test('percent split rounds by largest remainder', () {
      final s = computeSplit(SplitType.percent, 100, {
        'a': 3333,
        'b': 3333,
        'c': 3334,
      });
      expect(sum(s), 100);
      expect(s, {'a': 33, 'b': 33, 'c': 34});
      expect(
        () => computeSplit(SplitType.percent, 100, {'a': 5000}),
        throwsA(isA<SplitError>()),
      );
    });

    test('shares split is proportional and zero-share members pay nothing', () {
      final s = computeSplit(SplitType.shares, 1001, {'a': 2, 'b': 1, 'c': 0});
      expect(s['c'], 0);
      expect(sum(s), 1001);
      expect(s, {'a': 667, 'b': 334, 'c': 0});
    });

    test('rejects empty and zero amounts', () {
      expect(
        () => computeSplit(SplitType.equal, 0, {'a': 0}),
        throwsA(isA<SplitError>()),
      );
      expect(
        () => computeSplit(SplitType.equal, 10, {}),
        throwsA(isA<SplitError>()),
      );
    });

    test('parsePaise', () {
      expect(parsePaise('12'), 1200);
      expect(parsePaise('12.5'), 1250);
      expect(parsePaise('1,234.05'), 123405);
      expect(parsePaise('12.345'), isNull);
      expect(parsePaise('abc'), isNull);
    });
  });

  GroupData groupWith(List<Expense> ex, [List<Payment> pay = const []]) =>
      GroupData(
        id: 'g',
        name: 'Flat',
        members: const [
          Member(id: 'a', name: 'A'),
          Member(id: 'b', name: 'B'),
          Member(id: 'c', name: 'C'),
        ],
        expenses: ex,
        payments: pay,
      );

  Expense exp(
    String id,
    String payer,
    int amount,
    DateTime date, {
    String cat = 'Groceries',
  }) => Expense(
    id: id,
    title: id,
    amount: amount,
    payerId: payer,
    category: cat,
    date: date,
    splitType: SplitType.equal,
    inputs: const {'a': 0, 'b': 0, 'c': 0},
    shares: computeSplit(SplitType.equal, amount, {'a': 0, 'b': 0, 'c': 0}),
  );

  group('balances', () {
    test('net balances always sum to zero and payments settle', () {
      final d = DateTime(2026, 11, 3);
      final g = groupWith([
        exp('rent', 'a', 30000, d),
        exp('milk', 'b', 900, d),
      ]);
      final net = netBalances(g);
      expect(sum(net), 0);
      // rent 300.00 / 3 = 100.00 each, milk 9.00 / 3 = 3.00 each
      expect(net, {'a': 19700, 'b': -9400, 'c': -10300});

      final t = simplifyDebts(net);
      expect(t, const [Transfer('c', 'a', 10300), Transfer('b', 'a', 9400)]);

      final settled = groupWith(g.expenses, [
        for (final (i, x) in t.indexed)
          Payment(
            id: 'p$i',
            fromId: x.fromId,
            toId: x.toId,
            amount: x.amount,
            date: d,
          ),
      ]);
      expect(netBalances(settled).values.every((v) => v == 0), isTrue);
    });

    test('simplify needs at most n-1 transfers', () {
      final t = simplifyDebts({'a': 500, 'b': -200, 'c': -200, 'd': -100});
      expect(t.length, 3);
      expect(t.fold<int>(0, (s, x) => s + x.amount), 500);
    });
  });

  test('monthly summary groups by month and category, newest first', () {
    final g = groupWith([
      exp('rent', 'a', 30000, DateTime(2026, 11, 1), cat: 'Rent'),
      exp('veg', 'b', 600, DateTime(2026, 11, 20)),
      exp('wifi', 'c', 900, DateTime(2026, 10, 5), cat: 'Internet'),
    ]);
    final s = monthlySummaries(g);
    expect(s.map((m) => m.month), [DateTime(2026, 11), DateTime(2026, 10)]);
    expect(s.first.total, 30600);
    expect(s.first.byCategory.keys.first, 'Rent');
    expect(s.first.paidBy, {'a': 30000, 'b': 600});
    expect(sum(s.first.shareOf), 30600);
  });
}
