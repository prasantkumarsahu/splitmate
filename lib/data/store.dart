import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../domain/models.dart';
import '../sync/hlc.dart';
import 'db.dart';

const _uuid = Uuid();

/// All reads and writes of app data. Local writes stamp a new clock value
/// and sequence number; remote rows are merged with last-writer-wins.
class Store {
  final AppDatabase db;
  final String deviceId;
  final Hlc _clock;
  int _seq;

  final _localChanges = StreamController<void>.broadcast();

  /// Fires after every local write, so sync can push it soon.
  Stream<void> get localChanges => _localChanges.stream;

  Store._(this.db, this.deviceId, this._clock, this._seq);

  static Future<Store> open(AppDatabase db, {String? deviceId}) async {
    Future<String?> get(String k) async => (await (db.select(
      db.kv,
    )..where((t) => t.key.equals(k))).getSingleOrNull())?.value;
    var id = await get('deviceId');
    if (id == null) {
      id = deviceId ?? _uuid.v4();
      await db
          .into(db.kv)
          .insertOnConflictUpdate(KvRow(key: 'deviceId', value: id));
    }
    final clockStr = await get('clock');
    final clock = clockStr == null ? Hlc(id) : Hlc.parse(clockStr);
    final seq = int.tryParse(await get('seq') ?? '') ?? 0;
    return Store._(db, id, clock, seq);
  }

  Future<void> dispose() => _localChanges.close();

  // ---------------------------------------------------------------- settings

  Future<String?> setting(String key) async => (await (db.select(
    db.kv,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setSetting(String key, String value) =>
      db.into(db.kv).insertOnConflictUpdate(KvRow(key: key, value: value));

  Stream<String?> watchSetting(String key) => (db.select(
    db.kv,
  )..where((t) => t.key.equals(key))).watchSingleOrNull().map((r) => r?.value);

  // ------------------------------------------------------------------ groups

  Stream<List<GroupKey>> watchGroups() => (db.select(
    db.groupKeys,
  )..orderBy([(t) => OrderingTerm.desc(t.joinedAt)])).watch();

  Future<List<GroupKey>> groups() => db.select(db.groupKeys).get();

  Future<GroupKey?> groupKey(String groupId) => (db.select(
    db.groupKeys,
  )..where((t) => t.groupId.equals(groupId))).getSingleOrNull();

  /// Creates a group with you as the first member.
  Future<String> createGroup(String name, String myName) async {
    final groupId = _uuid.v4();
    final secret = base64Url.encode(
      List<int>.generate(32, (_) => Random.secure().nextInt(256)),
    );
    await db.transaction(() async {
      await db
          .into(db.groupKeys)
          .insert(
            GroupKey(
              groupId: groupId,
              secret: secret,
              name: name,
              joinedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
      await _put(groupId, Kind.group, groupId, {'name': name});
      await _put(
        groupId,
        Kind.member,
        _uuid.v4(),
        Member(id: '', name: myName, deviceId: deviceId).toJson(),
      );
    });
    _localChanges.add(null);
    return groupId;
  }

  /// Joins a group from an invite. Adds you as a member unless this device
  /// is already one (e.g. after reinstalling and re-joining).
  Future<void> joinGroup(Invite invite, String myName) async {
    await db.transaction(() async {
      await db
          .into(db.groupKeys)
          .insertOnConflictUpdate(
            GroupKey(
              groupId: invite.groupId,
              secret: invite.secret,
              name: invite.name,
              joinedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
      final data = await loadGroup(invite.groupId);
      if (!data.members.any((m) => m.deviceId == deviceId)) {
        await _put(
          invite.groupId,
          Kind.member,
          _uuid.v4(),
          Member(id: '', name: myName, deviceId: deviceId).toJson(),
        );
      }
    });
    _localChanges.add(null);
  }

  /// Removes the group from this phone only. Others keep their copy.
  Future<void> leaveGroup(String groupId) => db.transaction(() async {
    await (db.delete(db.records)..where((t) => t.groupId.equals(groupId))).go();
    await (db.delete(
      db.groupKeys,
    )..where((t) => t.groupId.equals(groupId))).go();
  });

  // ----------------------------------------------------------- group content

  Stream<GroupData> watchGroup(String groupId) =>
      (db.select(db.records)..where((t) => t.groupId.equals(groupId)))
          .watch()
          .map((rows) => decodeGroup(groupId, rows));

  Future<GroupData> loadGroup(String groupId) async => decodeGroup(
    groupId,
    await (db.select(
      db.records,
    )..where((t) => t.groupId.equals(groupId))).get(),
  );

  Future<void> renameGroup(String groupId, String name) =>
      _write(groupId, Kind.group, groupId, {'name': name});

  Future<String> saveMember(String groupId, Member m) async {
    final id = m.id.isEmpty ? _uuid.v4() : m.id;
    await _write(groupId, Kind.member, id, m.toJson());
    return id;
  }

  /// Soft-deletes a member but keeps their name so old expenses still read
  /// correctly.
  Future<void> deleteMember(String groupId, Member m) =>
      _write(groupId, Kind.member, m.id, m.toJson(), deleted: true);

  Future<String> saveExpense(String groupId, Expense e) async {
    final id = e.id.isEmpty ? _uuid.v4() : e.id;
    await _write(groupId, Kind.expense, id, e.toJson());
    return id;
  }

  Future<void> deleteExpense(String groupId, String id) =>
      _write(groupId, Kind.expense, id, null);

  Future<String> savePayment(String groupId, Payment p) async {
    final id = p.id.isEmpty ? _uuid.v4() : p.id;
    await _write(groupId, Kind.payment, id, p.toJson());
    return id;
  }

  Future<void> deletePayment(String groupId, String id) =>
      _write(groupId, Kind.payment, id, null);

  // ------------------------------------------------------------------- writes

  /// [data] null means delete.
  Future<void> _write(
    String groupId,
    String kind,
    String id,
    Map<String, dynamic>? data, {
    bool deleted = false,
  }) async {
    await db.transaction(() => _put(groupId, kind, id, data, deleted: deleted));
    _localChanges.add(null);
  }

  Future<void> _put(
    String groupId,
    String kind,
    String id,
    Map<String, dynamic>? data, {
    bool deleted = false,
  }) async {
    final hlc = _clock.tick();
    _seq++;
    await db
        .into(db.records)
        .insertOnConflictUpdate(
          RecordRow(
            id: id,
            groupId: groupId,
            kind: kind,
            hlc: hlc,
            origin: deviceId,
            seq: _seq,
            deleted: deleted || data == null,
            data: jsonEncode(data ?? const {}),
          ),
        );
    await _saveCounters();
  }

  Future<void> _saveCounters() async {
    await db
        .into(db.kv)
        .insertOnConflictUpdate(KvRow(key: 'clock', value: _clock.pack()));
    await db
        .into(db.kv)
        .insertOnConflictUpdate(KvRow(key: 'seq', value: '$_seq'));
  }

  // --------------------------------------------------------------------- sync

  /// For each device: the highest sequence number of its writes we hold in
  /// this group. Rows that were later overwritten drop out, so this can
  /// under-count; that only causes harmless re-sends, never missed rows.
  Future<Map<String, int>> vector(String groupId) async {
    final maxSeq = db.records.seq.max();
    final q = db.selectOnly(db.records)
      ..addColumns([db.records.origin, maxSeq])
      ..where(db.records.groupId.equals(groupId))
      ..groupBy([db.records.origin]);
    return {
      for (final r in await q.get())
        r.read(db.records.origin)!: r.read(maxSeq)!,
    };
  }

  /// Rows in [groupId] the holder of [theirVector] may not have yet.
  Future<List<RecordRow>> missingFor(
    String groupId,
    Map<String, int> theirVector,
  ) async {
    final rows = await (db.select(
      db.records,
    )..where((t) => t.groupId.equals(groupId))).get();
    return [
      for (final r in rows)
        if (r.seq > (theirVector[r.origin] ?? 0)) r,
    ];
  }

  /// Merges rows from another phone. Keeps whichever version has the newer
  /// clock, so applying the same rows twice or in any order gives the same
  /// result. Returns how many rows changed.
  Future<int> applyRemote(String groupId, List<RecordRow> rows) async {
    var changed = 0;
    await db.transaction(() async {
      for (final r in rows) {
        // Never accept rows for other groups.
        if (r.groupId != groupId) {
          continue;
        }
        _clock.receive(r.hlc);
        final existing = await (db.select(
          db.records,
        )..where((t) => t.id.equals(r.id))).getSingleOrNull();
        if (existing != null && existing.groupId != groupId) continue;
        if (existing == null || r.hlc.compareTo(existing.hlc) > 0) {
          await db.into(db.records).insertOnConflictUpdate(r);
          changed++;
        }
      }
      await _saveCounters();
      // Keep the group's display name in sync with its record.
      if (changed > 0) {
        final g = await loadGroup(groupId);
        await (db.update(db.groupKeys)..where((t) => t.groupId.equals(groupId)))
            .write(GroupKeysCompanion(name: Value(g.name)));
      }
    });
    return changed;
  }
}

/// Decodes a group's rows into domain objects, skipping deleted ones.
GroupData decodeGroup(String groupId, List<RecordRow> rows) {
  var name = 'Group';
  final members = <Member>[];
  final expenses = <Expense>[];
  final payments = <Payment>[];
  final deletedMembers = <Member>[];
  for (final r in rows) {
    final j = jsonDecode(r.data) as Map<String, dynamic>;
    switch (r.kind) {
      case Kind.group:
        if (!r.deleted) name = j['name'] as String? ?? name;
      case Kind.member:
        if (j.isEmpty) continue;
        (r.deleted ? deletedMembers : members).add(Member.fromJson(r.id, j));
      case Kind.expense:
        if (!r.deleted) expenses.add(Expense.fromJson(r.id, j));
      case Kind.payment:
        if (!r.deleted) payments.add(Payment.fromJson(r.id, j));
    }
  }
  members.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  expenses.sort((a, b) => b.date.compareTo(a.date));
  payments.sort((a, b) => b.date.compareTo(a.date));
  return GroupData(
    id: groupId,
    name: name,
    members: members,
    formerMembers: deletedMembers,
    expenses: expenses,
    payments: payments,
  );
}

/// What a friend needs to join a group: id, secret, and name.
class Invite {
  final String groupId;
  final String secret;
  final String name;
  const Invite(this.groupId, this.secret, this.name);

  static const _prefix = 'splitmate:';

  String encode() =>
      _prefix +
      base64Url.encode(
        utf8.encode(jsonEncode({'g': groupId, 's': secret, 'n': name})),
      );

  static Invite? decode(String text) {
    final t = text.trim();
    if (!t.startsWith(_prefix)) return null;
    try {
      final j =
          jsonDecode(utf8.decode(base64Url.decode(t.substring(_prefix.length))))
              as Map<String, dynamic>;
      return Invite(j['g'] as String, j['s'] as String, j['n'] as String);
    } catch (_) {
      return null;
    }
  }
}

/// Wire format for one record.
Map<String, dynamic> recordToJson(RecordRow r) => {
  'id': r.id,
  'g': r.groupId,
  'k': r.kind,
  'h': r.hlc,
  'o': r.origin,
  's': r.seq,
  'x': r.deleted,
  'd': r.data,
};

RecordRow recordFromJson(Map<String, dynamic> j) => RecordRow(
  id: j['id'] as String,
  groupId: j['g'] as String,
  kind: j['k'] as String,
  hlc: j['h'] as String,
  origin: j['o'] as String,
  seq: j['s'] as int,
  deleted: j['x'] as bool,
  data: j['d'] as String,
);
