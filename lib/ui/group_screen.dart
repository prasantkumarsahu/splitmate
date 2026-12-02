import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../domain/balances.dart';
import '../domain/models.dart';
import '../domain/split.dart';
import '../domain/summary.dart';
import '../providers.dart';
import 'expense_screen.dart';
import 'home_screen.dart';
import 'invite_screens.dart';
import 'sync_widgets.dart';

class GroupScreen extends ConsumerWidget {
  final String groupId;
  const GroupScreen({super.key, required this.groupId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(groupProvider(groupId));
    final g = async.value;
    if (g == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(g.name),
          actions: [
            const SyncChip(),
            IconButton(
              tooltip: 'Invite',
              icon: const Icon(Icons.person_add_alt_1_rounded),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => InviteScreen(groupId: groupId),
                ),
              ),
            ),
            PopupMenuButton<String>(
              onSelected: (v) => _menu(context, ref, g, v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'members', child: Text('Members')),
                PopupMenuItem(value: 'rename', child: Text('Rename group')),
                PopupMenuItem(
                  value: 'leave',
                  child: Text('Remove from this phone'),
                ),
              ],
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Expenses'),
              Tab(text: 'Balances'),
              Tab(text: 'Summary'),
            ],
          ),
        ),
        body: RefreshIndicator(
          onRefresh: () => ref.read(syncProvider).syncNow(),
          notificationPredicate: (n) => n.depth == 1,
          child: TabBarView(
            children: [_ExpensesTab(g), _BalancesTab(g), _SummaryTab(g)],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ExpenseScreen(groupId: groupId)),
          ),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add expense'),
        ),
      ),
    );
  }

  Future<void> _menu(
    BuildContext context,
    WidgetRef ref,
    GroupData g,
    String v,
  ) async {
    final store = ref.read(storeProvider);
    switch (v) {
      case 'members':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => MembersScreen(groupId: groupId)),
        );
      case 'rename':
        final n = await promptText(
          context,
          title: 'Rename group',
          label: 'Group name',
          initial: g.name,
        );
        if (n != null && n.isNotEmpty) await store.renameGroup(groupId, n);
      case 'leave':
        final ok = await confirm(
          context,
          title: 'Remove "${g.name}" from this phone?',
          body:
              'Your friends keep their copy. You can rejoin later with the invite '
              'code and everything will sync back.',
          action: 'Remove',
        );
        if (ok && context.mounted) {
          Navigator.pop(context);
          await store.leaveGroup(groupId);
        }
    }
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

// ------------------------------------------------------------------ expenses

class _ExpensesTab extends ConsumerWidget {
  final GroupData g;
  const _ExpensesTab(this.g);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = g.me(ref.watch(storeProvider).deviceId);
    final items = <(DateTime, Object)>[
      for (final e in g.expenses) (e.date, e),
      for (final p in g.payments) (p.date, p),
    ]..sort((a, b) => b.$1.compareTo(a.$1));

    if (items.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 120),
          Icon(Icons.receipt_long_rounded, size: 56),
          SizedBox(height: 12),
          Center(child: Text('No expenses yet. Tap "Add expense".')),
        ],
      );
    }
    final monthFmt = DateFormat('MMMM yyyy');
    final children = <Widget>[];
    String? lastMonth;
    for (final (date, item) in items) {
      final m = monthFmt.format(date);
      if (m != lastMonth) {
        lastMonth = m;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(
              m,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        );
      }
      children.add(
        item is Expense
            ? _ExpenseTile(g: g, e: item, meId: me?.id)
            : _PaymentTile(g: g, p: item as Payment),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 100),
      children: children,
    );
  }
}

class _ExpenseTile extends StatelessWidget {
  final GroupData g;
  final Expense e;
  final String? meId;
  const _ExpenseTile({required this.g, required this.e, this.meId});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final payer = e.payerId == meId ? 'You' : g.nameOf(e.payerId);
    String? mineLabel;
    var mine = 0;
    if (meId != null) {
      final share = e.shares[meId] ?? 0;
      mine = (e.payerId == meId ? e.amount : 0) - share;
      if (mine > 0) mineLabel = 'you lent\n${money(mine)}';
      if (mine < 0) mineLabel = 'you owe\n${money(-mine)}';
      if (mine == 0) mineLabel = 'not involved';
      if (mine == 0 && share > 0) mineLabel = 'your share\npaid';
    }
    final c = categoryColor(e.category);
    return ListTile(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ExpenseScreen(groupId: g.id, existing: e),
        ),
      ),
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(categoryIcon(e.category), color: c),
      ),
      title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '$payer paid ${money(e.amount)} · ${DateFormat('d MMM').format(e.date)}',
      ),
      trailing: mineLabel == null
          ? null
          : Text(
              mineLabel,
              textAlign: TextAlign.right,
              style: t.bodySmall?.copyWith(
                color: mine == 0
                    ? cs.onSurfaceVariant
                    : balanceColor(context, mine),
                fontWeight: FontWeight.w600,
              ),
            ),
    );
  }
}

class _PaymentTile extends ConsumerWidget {
  final GroupData g;
  final Payment p;
  const _PaymentTile({required this.g, required this.p});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: owedColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.payments_rounded, color: owedColor),
      ),
      title: Text('${g.nameOf(p.fromId)} paid ${g.nameOf(p.toId)}'),
      subtitle: Text(
        '${money(p.amount)} · ${DateFormat('d MMM').format(p.date)}${p.note.isEmpty ? '' : ' · ${p.note}'}',
      ),
      trailing: IconButton(
        icon: Icon(Icons.delete_outline_rounded, color: cs.onSurfaceVariant),
        onPressed: () async {
          final ok = await confirm(
            context,
            title: 'Delete this payment?',
            body: 'Balances will go back to how they were before it.',
            action: 'Delete',
          );
          if (ok) await ref.read(storeProvider).deletePayment(g.id, p.id);
        },
      ),
    );
  }
}

// ------------------------------------------------------------------ balances

class _BalancesTab extends ConsumerWidget {
  final GroupData g;
  const _BalancesTab(this.g);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final me = g.me(ref.watch(storeProvider).deviceId);
    final net = netBalances(g);
    final transfers = simplifyDebts(net);
    final people = [
      ...g.members,
      ...g.formerMembers.where((m) => (net[m.id] ?? 0) != 0),
    ];
    String who(String id) => id == me?.id ? 'You' : g.nameOf(id);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        Text('Suggested payments', style: t.titleMedium),
        const SizedBox(height: 4),
        Text(
          'The fewest payments that settle everyone.',
          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        if (transfers.isEmpty)
          Card(
            color: cs.surfaceContainerHigh,
            child: const ListTile(
              leading: Icon(Icons.celebration_rounded, color: owedColor),
              title: Text('Everyone is settled up'),
            ),
          )
        else
          Card(
            color: cs.surfaceContainerHigh,
            child: Column(
              children: [
                for (final tr in transfers)
                  ListTile(
                    title: Text('${who(tr.fromId)} → ${who(tr.toId)}'),
                    subtitle: Text(
                      money(tr.amount),
                      style: t.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: () => showPaymentSheet(
                        context,
                        g,
                        fromId: tr.fromId,
                        toId: tr.toId,
                        amount: tr.amount,
                      ),
                      child: const Text('Settle'),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 24),
        Text('Balances', style: t.titleMedium),
        const SizedBox(height: 8),
        Card(
          color: cs.surfaceContainerHigh,
          child: Column(
            children: [
              for (final m in people)
                ListTile(
                  leading: MemberAvatar(m),
                  title: Text(m.id == me?.id ? '${m.name} (you)' : m.name),
                  trailing: Text(
                    switch (net[m.id] ?? 0) {
                      > 0 && final v => 'gets back ${money(v)}',
                      < 0 && final v => 'owes ${money(-v)}',
                      _ => 'settled',
                    },
                    style: t.bodyMedium?.copyWith(
                      color: balanceColor(context, net[m.id] ?? 0),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: g.members.length < 2
              ? null
              : () => showPaymentSheet(context, g),
          icon: const Icon(Icons.payments_outlined),
          label: const Text('Record a payment'),
        ),
      ],
    );
  }
}

/// Records "A paid B ₹X" to settle up.
Future<void> showPaymentSheet(
  BuildContext context,
  GroupData g, {
  String? fromId,
  String? toId,
  int? amount,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) =>
        _PaymentSheet(g: g, fromId: fromId, toId: toId, amount: amount),
  );
}

class _PaymentSheet extends ConsumerStatefulWidget {
  final GroupData g;
  final String? fromId, toId;
  final int? amount;
  const _PaymentSheet({required this.g, this.fromId, this.toId, this.amount});

  @override
  ConsumerState<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends ConsumerState<_PaymentSheet> {
  late String? from = widget.fromId ?? widget.g.members.first.id;
  late String? to =
      widget.toId ??
      widget.g.members
          .firstWhere((m) => m.id != from, orElse: () => widget.g.members.first)
          .id;
  late final amount = TextEditingController(
    text: widget.amount == null ? '' : paiseToInput(widget.amount!),
  );
  final note = TextEditingController();
  String? error;

  Future<void> _save() async {
    final p = parsePaise(amount.text);
    if (p == null || p <= 0) return setState(() => error = 'Enter an amount');
    if (from == to) return setState(() => error = 'Pick two different people');
    await ref
        .read(storeProvider)
        .savePayment(
          widget.g.id,
          Payment(
            id: '',
            fromId: from!,
            toId: to!,
            amount: p,
            date: DateTime.now(),
            note: note.text.trim(),
          ),
        );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final members = widget.g.members;
    DropdownMenuItem<String> item(m) =>
        DropdownMenuItem(value: m.id as String, child: Text(m.name as String));
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Record a payment',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: from,
                  decoration: const InputDecoration(labelText: 'Who paid'),
                  items: members.map(item).toList(),
                  onChanged: (v) => setState(() => from = v),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.arrow_forward_rounded),
              ),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: to,
                  decoration: const InputDecoration(labelText: 'To'),
                  items: members.map(item).toList(),
                  onChanged: (v) => setState(() => to = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: '₹ ',
              errorText: error,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: note,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              hintText: 'UPI, cash…',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('Save payment')),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------- summary

class _SummaryTab extends ConsumerStatefulWidget {
  final GroupData g;
  const _SummaryTab(this.g);

  @override
  ConsumerState<_SummaryTab> createState() => _SummaryTabState();
}

class _SummaryTabState extends ConsumerState<_SummaryTab> {
  int index = 0;

  @override
  Widget build(BuildContext context) {
    final g = widget.g;
    final months = monthlySummaries(g);
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    if (months.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 120),
          Icon(Icons.pie_chart_outline_rounded, size: 56),
          SizedBox(height: 12),
          Center(child: Text('Add expenses to see monthly totals.')),
        ],
      );
    }
    final i = index.clamp(0, months.length - 1);
    final s = months[i];
    final meId = g.me(ref.watch(storeProvider).deviceId)?.id;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var k = 0; k < months.length; k++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(DateFormat('MMM yyyy').format(months[k].month)),
                    selected: k == i,
                    onSelected: (_) => setState(() => index = k),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: cs.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Spent in ${DateFormat('MMMM').format(s.month)}',
                  style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer),
                ),
                const SizedBox(height: 4),
                Text(
                  money(s.total),
                  style: t.headlineMedium?.copyWith(
                    color: cs.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${s.count} expense${s.count == 1 ? '' : 's'}'
                  '${meId == null ? '' : ' · your share ${money(s.shareOf[meId] ?? 0)}'}',
                  style: t.bodySmall?.copyWith(color: cs.onPrimaryContainer),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text('By category', style: t.titleMedium),
        const SizedBox(height: 8),
        for (final e in s.byCategory.entries)
          _Bar(
            icon: categoryIcon(e.key),
            color: categoryColor(e.key),
            label: e.key,
            value: e.value,
            total: s.total,
          ),
        const SizedBox(height: 20),
        Text('By person', style: t.titleMedium),
        const SizedBox(height: 8),
        Card(
          color: cs.surfaceContainerHigh,
          child: Column(
            children: [
              for (final id in {...s.shareOf.keys, ...s.paidBy.keys})
                ListTile(
                  leading: g.member(id) == null
                      ? null
                      : MemberAvatar(g.member(id)!),
                  title: Text(g.nameOf(id)),
                  subtitle: Text('Paid ${money(s.paidBy[id] ?? 0)}'),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        money(s.shareOf[id] ?? 0),
                        style: t.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text('share', style: t.bodySmall),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final int value;
  final int total;
  const _Bar({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final pct = total == 0 ? 0.0 : value / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(label)),
                    Text('${money(value)}  ·  ${(pct * 100).round()}%'),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: pct,
                    minHeight: 8,
                    color: color,
                    backgroundColor: color.withValues(alpha: 0.15),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------- members

class MembersScreen extends ConsumerWidget {
  final String groupId;
  const MembersScreen({super.key, required this.groupId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = ref.watch(groupProvider(groupId)).value;
    final store = ref.watch(storeProvider);
    if (g == null) return const Scaffold();
    final net = netBalances(g);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Members')),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Text(
              'Friends who join with the invite code are added automatically. '
              'Add someone here only if they don\'t use the app.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
          for (final m in g.members)
            ListTile(
              leading: MemberAvatar(m),
              title: Text(m.name),
              subtitle: Text(
                m.deviceId == store.deviceId
                    ? 'You'
                    : m.deviceId == null
                    ? 'Added manually'
                    : 'Uses SplitMate',
              ),
              trailing: PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'rename') {
                    final n = await promptText(
                      context,
                      title: 'Rename',
                      label: 'Name',
                      initial: m.name,
                    );
                    if (n != null && n.isNotEmpty) {
                      await store.saveMember(
                        groupId,
                        Member(id: m.id, name: n, deviceId: m.deviceId),
                      );
                    }
                  } else if (v == 'remove' && context.mounted) {
                    if ((net[m.id] ?? 0) != 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '${m.name} must settle up before being removed.',
                          ),
                        ),
                      );
                      return;
                    }
                    final ok = await confirm(
                      context,
                      title: 'Remove ${m.name}?',
                      body: 'Past expenses keep their name.',
                      action: 'Remove',
                    );
                    if (ok) await store.deleteMember(groupId, m);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'remove', child: Text('Remove')),
                ],
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final n = await promptText(
            context,
            title: 'Add member',
            label: 'Name',
          );
          if (n != null && n.isNotEmpty) {
            await store.saveMember(groupId, Member(id: '', name: n));
          }
        },
        icon: const Icon(Icons.person_add_rounded),
        label: const Text('Add member'),
      ),
    );
  }
}
