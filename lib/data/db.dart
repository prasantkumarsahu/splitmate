import 'package:drift/drift.dart';

part 'db.g.dart';

/// Every synced object (group name, member, expense, payment) is one row.
/// The newest version by [hlc] wins; deletes keep the row with deleted=true
/// so the delete itself can sync to other phones.
@DataClassName('RecordRow')
class Records extends Table {
  TextColumn get id => text()();
  TextColumn get groupId => text()();
  TextColumn get kind => text()();
  TextColumn get hlc => text()();

  /// Device that wrote this version, and its per-device sequence number.
  /// Peers use (origin, seq) to work out which rows the other side lacks.
  TextColumn get origin => text()();
  IntColumn get seq => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get data => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Groups this phone belongs to, with the shared secret that signs sync
/// traffic. Never synced.
@DataClassName('GroupKey')
class GroupKeys extends Table {
  TextColumn get groupId => text()();
  TextColumn get secret => text()();
  TextColumn get name => text()();
  IntColumn get joinedAt => integer()();

  @override
  Set<Column> get primaryKey => {groupId};
}

/// Local settings: device id, your name, clock and sequence counters.
@DataClassName('KvRow')
class Kv extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [Records, GroupKeys, Kv])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement(
        'CREATE INDEX records_group_origin ON records (group_id, origin, seq)',
      );
    },
  );
}
