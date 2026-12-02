/// Turns an expense total into per-member shares, all in integer paise.
///
/// Every function returns shares that add up to exactly [total]; leftover
/// paise from rounding go to the members with the largest fractional part
/// (ties broken by input order), so nobody silently loses or gains money.
library;

enum SplitType { equal, exact, percent, shares }

extension SplitTypeLabel on SplitType {
  String get label => switch (this) {
    SplitType.equal => 'Equally',
    SplitType.exact => 'Exact amounts',
    SplitType.percent => 'Percentages',
    SplitType.shares => 'Shares',
  };
}

class SplitError implements Exception {
  final String message;
  SplitError(this.message);
  @override
  String toString() => message;
}

/// Computes shares.
///
/// [inputs] maps memberId to the user's input for that member:
/// - equal: ignored values (only the keys matter)
/// - exact: paise owed by that member
/// - percent: percentage in hundredths of a percent (25.5% = 2550)
/// - shares: integer weight (e.g. 2 for a member who uses twice as much)
Map<String, int> computeSplit(
  SplitType type,
  int total,
  Map<String, int> inputs,
) {
  if (total <= 0) throw SplitError('Amount must be more than zero');
  final members = inputs.keys.toList();
  if (members.isEmpty) throw SplitError('Pick at least one person');

  switch (type) {
    case SplitType.equal:
      return _proportional(total, {for (final m in members) m: 1});
    case SplitType.exact:
      final sum = inputs.values.fold<int>(0, (a, b) => a + b);
      if (inputs.values.any((v) => v < 0)) {
        throw SplitError('Amounts cannot be negative');
      }
      if (sum != total) {
        throw SplitError(
          'Amounts add up to ${formatPaise(sum)}, not ${formatPaise(total)}',
        );
      }
      return Map.of(inputs);
    case SplitType.percent:
      final sum = inputs.values.fold<int>(0, (a, b) => a + b);
      if (inputs.values.any((v) => v < 0)) {
        throw SplitError('Percentages cannot be negative');
      }
      if (sum != 10000) {
        throw SplitError(
          'Percentages add up to ${(sum / 100).toStringAsFixed(2)}%, not 100%',
        );
      }
      return _proportional(total, inputs);
    case SplitType.shares:
      if (inputs.values.any((v) => v < 0)) {
        throw SplitError('Shares cannot be negative');
      }
      if (inputs.values.every((v) => v == 0)) {
        throw SplitError('Give at least one person a share');
      }
      return _proportional(total, inputs);
  }
}

/// Largest-remainder apportionment of [total] by integer [weights].
Map<String, int> _proportional(int total, Map<String, int> weights) {
  final sumW = weights.values.fold<int>(0, (a, b) => a + b);
  final result = <String, int>{};
  final remainders = <MapEntry<String, int>>[];
  var assigned = 0;
  for (final e in weights.entries) {
    final exact = total * e.value; // numerator over sumW
    final base = exact ~/ sumW;
    result[e.key] = base;
    assigned += base;
    remainders.add(MapEntry(e.key, exact % sumW));
  }
  // The leftover is always smaller than the number of members with a
  // non-zero remainder, so one extra paisa each for the top ones is enough.
  final left = total - assigned;
  // List.sort is not guaranteed stable, so break ties by input position.
  final indexed = [
    for (var i = 0; i < remainders.length; i++) (i, remainders[i]),
  ];
  indexed.sort((a, b) {
    final c = b.$2.value.compareTo(a.$2.value);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  for (var i = 0; i < left; i++) {
    final key = indexed[i].$2.key;
    result[key] = result[key]! + 1;
  }
  return result;
}

/// Parses "123.45" / "123" / "1,234.5" into paise. Returns null if invalid.
int? parsePaise(String text) {
  final t = text.replaceAll(',', '').replaceAll('₹', '').trim();
  if (t.isEmpty) return null;
  final m = RegExp(r'^(\d+)(?:\.(\d{0,2}))?$').firstMatch(t);
  if (m == null) return null;
  final rupees = int.parse(m.group(1)!);
  final frac = (m.group(2) ?? '').padRight(2, '0');
  return rupees * 100 + int.parse(frac.isEmpty ? '0' : frac);
}

/// Parses a percentage like "33.33" into hundredths (3333).
int? parseHundredths(String text) => parsePaise(text.replaceAll('%', ''));

/// Plain formatting used in error messages and tests: "₹1234.50".
String formatPaise(int paise) {
  final neg = paise < 0;
  final a = paise.abs();
  final s = '₹${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
  return neg ? '-$s' : s;
}
