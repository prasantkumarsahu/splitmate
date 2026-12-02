import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splitmate/data/db.dart';
import 'package:splitmate/data/store.dart';
import 'package:splitmate/domain/models.dart';
import 'package:splitmate/domain/split.dart';
import 'package:splitmate/sync/hlc.dart';
import 'package:splitmate/sync/peer_sync.dart';

Future<Store> newStore(String id) =>
    Store.open(AppDatabase(NativeDatabase.memory()), deviceId: id);

Expense expense(
  String payer,
  int amount,
  List<String> members, {
  String id = '',
  String title = 'Milk',
}) => Expense(
  id: id,
  title: title,
  amount: amount,
  payerId: payer,
  category: 'Groceries',
  date: DateTime(2026, 12, 1),
  splitType: SplitType.equal,
  inputs: {for (final m in members) m: 0},
  shares: computeSplit(SplitType.equal, amount, {
    for (final m in members) m: 0,
  }),
);

/// In-process sync: copy what each side lacks, both ways.
Future<void> exchange(Store a, Store b, String g) async {
  final toB = await a.missingFor(g, await b.vector(g));
  final toA = await b.missingFor(g, await a.vector(g));
  await b.applyRemote(g, toB);
  await a.applyRemote(g, toA);
}

Future<String> snapshot(Store s, String g) async {
  final rows = await (s.db.select(
    s.db.records,
  )..where((t) => t.groupId.equals(g))).get();
  rows.sort((x, y) => x.id.compareTo(y.id));
  return rows.map((r) => '${r.id}|${r.hlc}|${r.deleted}|${r.data}').join('\n');
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('hlc orders by time, then counter, and survives a slow clock', () {
    final a = Hlc('a');
    final t1 = a.tick(1000);
    final t2 = a.tick(1000);
    expect(t2.compareTo(t1), greaterThan(0));
    final b = Hlc('b');
    b.receive(t2, 500); // b's clock is behind
    final t3 = b.tick(500);
    expect(t3.compareTo(t2), greaterThan(0));
    expect(Hlc.parse(t3).node, 'b');
  });

  group('merge', () {
    late Store a, b, c;
    late String g;
    late Invite invite;

    setUp(() async {
      a = await newStore('dev-a');
      b = await newStore('dev-b');
      c = await newStore('dev-c');
      g = await a.createGroup('Flat 4B', 'Asha');
      final k = (await a.groupKey(g))!;
      invite = Invite(g, k.secret, k.name);
      await b.joinGroup(invite, 'Bala');
      await c.joinGroup(invite, 'Chitra');
    });

    test('invite round-trips through text', () {
      final back = Invite.decode(invite.encode())!;
      expect(back.groupId, g);
      expect(back.secret, invite.secret);
      expect(Invite.decode('hello'), isNull);
    });

    test('two phones converge after independent edits', () async {
      await exchange(a, b, g);
      final members = (await a.loadGroup(g)).members.map((m) => m.id).toList();
      expect(members.length, 2);
      await a.saveExpense(g, expense(members[0], 900, members, title: 'Milk'));
      await b.saveExpense(
        g,
        expense(members[1], 30000, members, title: 'Rent'),
      );
      await exchange(a, b, g);
      expect(await snapshot(a, g), await snapshot(b, g));
      expect((await b.loadGroup(g)).expenses.length, 2);
      expect((await b.loadGroup(g)).name, 'Flat 4B');
    });

    test('changes relay through a middle phone (A→B→C)', () async {
      final eid = await a.saveExpense(
        g,
        expense('x', 500, ['x'], title: 'Tea'),
      );
      await exchange(a, b, g);
      await exchange(b, c, g);
      final cg = await c.loadGroup(g);
      expect(cg.expenses.single.id, eid);
      expect(cg.members.length, 3); // Asha, Bala, Chitra
    });

    test('concurrent edits: newest wins everywhere, in any order', () async {
      final id = await a.saveExpense(g, expense('x', 100, ['x'], title: 'v0'));
      await exchange(a, b, g);
      await a.saveExpense(g, expense('x', 100, ['x'], id: id, title: 'from A'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await b.saveExpense(g, expense('x', 100, ['x'], id: id, title: 'from B'));
      // Sync B↔C first, then A↔C, then A↔B: everyone ends on "from B".
      await exchange(b, c, g);
      await exchange(a, c, g);
      await exchange(a, b, g);
      for (final s in [a, b, c]) {
        expect((await s.loadGroup(g)).expenses.single.title, 'from B');
      }
      expect(await snapshot(a, g), await snapshot(c, g));
    });

    test(
      'a delete syncs and a later edit does not resurrect stale data',
      () async {
        final id = await a.saveExpense(g, expense('x', 100, ['x']));
        await exchange(a, b, g);
        await b.deleteExpense(g, id);
        await exchange(a, b, g);
        expect((await a.loadGroup(g)).expenses, isEmpty);
        // Re-applying old rows changes nothing.
        final old = await a.missingFor(g, const {});
        expect(await b.applyRemote(g, old), 0);
      },
    );

    test('rows for another group are ignored', () async {
      final other = await a.createGroup('Trip', 'Asha');
      final rows = await a.missingFor(other, const {});
      expect(await b.applyRemote(g, rows), 0);
    });
  });

  group('over HTTP', () {
    test('syncs over localhost and rejects a wrong secret', () async {
      final a = await newStore('dev-a');
      final b = await newStore('dev-b');
      final g = await a.createGroup('Flat', 'Asha');
      final k = (await a.groupKey(g))!;
      await b.joinGroup(Invite(g, k.secret, k.name), 'Bala');
      await a.saveExpense(g, expense('x', 1234, ['x']));

      final server = PeerServer(a, myName: () => 'Asha');
      final port = await server.start();
      final client = PeerClient(b, myName: () => 'Bala');
      final results = await client.syncAll('127.0.0.1', port);
      expect(results.single.peerName, 'Asha');
      expect(results.single.received, greaterThan(0));
      expect(await snapshot(a, g), await snapshot(b, g));

      // A phone with the right group id but wrong secret is refused.
      final evil = await newStore('dev-evil');
      await evil.joinGroup(Invite(g, 'wrong-secret', 'Flat'), 'Eve');
      final evilClient = PeerClient(evil, myName: () => 'Eve');
      await expectLater(
        evilClient.syncAll('127.0.0.1', port),
        throwsA(isA<SyncException>().having((e) => e.status, 'status', 401)),
      );
      expect((await a.loadGroup(g)).members.map((m) => m.name), [
        'Asha',
        'Bala',
      ]);

      // A group the server doesn't have is skipped, not an error.
      final c = await newStore('dev-c');
      await c.createGroup('Other', 'Chitra');
      expect(
        await PeerClient(c, myName: () => 'C').syncAll('127.0.0.1', port),
        isEmpty,
      );

      client.close();
      evilClient.close();
      await server.stop();
    });
  });
}
