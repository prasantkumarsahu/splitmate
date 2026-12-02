import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'data/db.dart';
import 'data/store.dart';
import 'domain/models.dart';
import 'sync/sync_service.dart';

/// Both are created in main() and injected with overrides.
final storeProvider = Provider<Store>((ref) => throw UnimplementedError());
final syncProvider = Provider<SyncService>((ref) => throw UnimplementedError());

final myNameProvider = StreamProvider<String?>(
  (ref) => ref.watch(storeProvider).watchSetting('myName'),
);

final groupsProvider = StreamProvider<List<GroupKey>>(
  (ref) => ref.watch(storeProvider).watchGroups(),
);

final groupProvider = StreamProvider.family<GroupData, String>(
  (ref, id) => ref.watch(storeProvider).watchGroup(id),
);

extension MeInGroup on GroupData {
  /// The member that is the person holding this phone.
  Member? me(String deviceId) {
    for (final m in members) {
      if (m.deviceId == deviceId) return m;
    }
    return null;
  }
}

final _money = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 2,
);
final _moneyWhole = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 0,
);

/// ₹1,23,456 or ₹99.50 (Indian digit grouping, decimals only when needed).
String money(int paise) {
  final v = paise.abs() / 100;
  final s = paise % 100 == 0 ? _moneyWhole.format(v) : _money.format(v);
  return paise < 0 ? '-$s' : s;
}

/// Paise to an editable text value: 1250 -> "12.5", 1200 -> "12".
String paiseToInput(int paise) {
  if (paise % 100 == 0) return '${paise ~/ 100}';
  final s = (paise / 100).toStringAsFixed(2);
  return s.endsWith('0') ? s.substring(0, s.length - 1) : s;
}

IconData categoryIcon(String c) => switch (c) {
  'Groceries' => Icons.shopping_basket_outlined,
  'Rent' => Icons.home_outlined,
  'Utilities' => Icons.bolt_outlined,
  'Internet' => Icons.wifi,
  'Food' => Icons.restaurant_outlined,
  'Household' => Icons.cleaning_services_outlined,
  'Transport' => Icons.directions_car_outlined,
  _ => Icons.receipt_long_outlined,
};

Color categoryColor(String c) => switch (c) {
  'Groceries' => const Color(0xFF2E7D32),
  'Rent' => const Color(0xFF5E35B1),
  'Utilities' => const Color(0xFFF9A825),
  'Internet' => const Color(0xFF0277BD),
  'Food' => const Color(0xFFD84315),
  'Household' => const Color(0xFF00897B),
  'Transport' => const Color(0xFF6D4C41),
  _ => const Color(0xFF546E7A),
};

/// Green for money coming to you, red for money you owe.
const owedColor = Color(0xFF1B8A5A);
const oweColor = Color(0xFFD1453B);

Color balanceColor(BuildContext context, int v) => v > 0
    ? owedColor
    : v < 0
    ? oweColor
    : Theme.of(context).colorScheme.onSurfaceVariant;

String initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  return parts.take(2).map((p) => p[0].toUpperCase()).join();
}

Color avatarColor(String id) {
  const palette = [
    Color(0xFF00897B),
    Color(0xFF5E35B1),
    Color(0xFFD81B60),
    Color(0xFF3949AB),
    Color(0xFFF4511E),
    Color(0xFF43A047),
    Color(0xFF8E24AA),
    Color(0xFF1E88E5),
  ];
  return palette[id.hashCode.abs() % palette.length];
}

class MemberAvatar extends StatelessWidget {
  final Member member;
  final double radius;
  const MemberAvatar(this.member, {super.key, this.radius = 18});

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: avatarColor(member.id),
    child: Text(
      initials(member.name),
      style: TextStyle(
        color: Colors.white,
        fontSize: radius * 0.75,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
