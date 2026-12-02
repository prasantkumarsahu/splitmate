import 'split.dart';

/// Kinds of synced records. Every record belongs to one group.
abstract final class Kind {
  static const group = 'group';
  static const member = 'member';
  static const expense = 'expense';
  static const payment = 'payment';
}

class Member {
  final String id;
  final String name;

  /// Set when this member is a person using the app on that device.
  final String? deviceId;

  const Member({required this.id, required this.name, this.deviceId});

  factory Member.fromJson(String id, Map<String, dynamic> j) => Member(
    id: id,
    name: j['name'] as String,
    deviceId: j['deviceId'] as String?,
  );

  Map<String, dynamic> toJson() => {'name': name, 'deviceId': deviceId};
}

class Expense {
  final String id;
  final String title;
  final int amount; // paise
  final String payerId;
  final String category;
  final DateTime date;
  final SplitType splitType;

  /// What the user typed per member (meaning depends on [splitType]).
  final Map<String, int> inputs;

  /// Final paise owed per member; always sums to [amount].
  final Map<String, int> shares;
  final String note;

  const Expense({
    required this.id,
    required this.title,
    required this.amount,
    required this.payerId,
    required this.category,
    required this.date,
    required this.splitType,
    required this.inputs,
    required this.shares,
    this.note = '',
  });

  factory Expense.fromJson(String id, Map<String, dynamic> j) => Expense(
    id: id,
    title: j['title'] as String,
    amount: j['amount'] as int,
    payerId: j['payerId'] as String,
    category: j['category'] as String? ?? 'Other',
    date: DateTime.fromMillisecondsSinceEpoch(j['date'] as int),
    splitType: SplitType.values.byName(j['splitType'] as String),
    inputs: Map<String, int>.from(j['inputs'] as Map),
    shares: Map<String, int>.from(j['shares'] as Map),
    note: j['note'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'amount': amount,
    'payerId': payerId,
    'category': category,
    'date': date.millisecondsSinceEpoch,
    'splitType': splitType.name,
    'inputs': inputs,
    'shares': shares,
    'note': note,
  };
}

class Payment {
  final String id;
  final String fromId; // who paid back
  final String toId; // who received
  final int amount; // paise
  final DateTime date;
  final String note;

  const Payment({
    required this.id,
    required this.fromId,
    required this.toId,
    required this.amount,
    required this.date,
    this.note = '',
  });

  factory Payment.fromJson(String id, Map<String, dynamic> j) => Payment(
    id: id,
    fromId: j['fromId'] as String,
    toId: j['toId'] as String,
    amount: j['amount'] as int,
    date: DateTime.fromMillisecondsSinceEpoch(j['date'] as int),
    note: j['note'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'fromId': fromId,
    'toId': toId,
    'amount': amount,
    'date': date.millisecondsSinceEpoch,
    'note': note,
  };
}

/// Everything known about one group, decoded from its records.
class GroupData {
  final String id;
  final String name;
  final List<Member> members; // current members
  final List<Member> formerMembers; // removed, kept for names in history
  final List<Expense> expenses; // newest first
  final List<Payment> payments; // newest first

  const GroupData({
    required this.id,
    required this.name,
    required this.members,
    this.formerMembers = const [],
    required this.expenses,
    required this.payments,
  });

  Member? member(String id) {
    for (final m in members) {
      if (m.id == id) return m;
    }
    for (final m in formerMembers) {
      if (m.id == id) return m;
    }
    return null;
  }

  String nameOf(String memberId) => member(memberId)?.name ?? 'Someone';
}

const categories = <String>[
  'Groceries',
  'Rent',
  'Utilities',
  'Internet',
  'Food',
  'Household',
  'Transport',
  'Other',
];
