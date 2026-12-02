import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db.dart';
import '../domain/balances.dart';
import '../providers.dart';
import 'group_screen.dart';
import 'invite_screens.dart';
import 'sync_widgets.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  Future<void> _createGroup(BuildContext context, WidgetRef ref) async {
    final name = await promptText(
      context,
      title: 'New group',
      label: 'Group name',
      hint: 'e.g. Flat 4B, Goa trip',
    );
    if (name == null || name.isEmpty) return;
    final store = ref.read(storeProvider);
    final me = ref.read(myNameProvider).value ?? 'Me';
    final id = await store.createGroup(name, me);
    if (context.mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => GroupScreen(groupId: id)),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(groupsProvider).value ?? const <GroupKey>[];
    final me = ref.watch(myNameProvider).value ?? '';
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'SplitMate',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          const SyncChip(),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'name') {
                final n = await promptText(
                  context,
                  title: 'Your name',
                  label: 'Name',
                  initial: me,
                );
                if (n != null && n.isNotEmpty) {
                  await ref.read(storeProvider).setSetting('myName', n);
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'name', child: Text('Change my name')),
            ],
          ),
        ],
      ),
      body: groups.isEmpty
          ? _Empty(onCreate: () => _createGroup(context, ref))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                  child: Text('Hi $me 👋', style: t.titleMedium),
                ),
                for (final g in groups) ...[
                  _GroupCard(group: g),
                  const SizedBox(height: 10),
                ],
              ],
            ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.small(
            heroTag: 'join',
            tooltip: 'Join a group',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const JoinScreen()),
            ),
            child: const Icon(Icons.qr_code_scanner_rounded),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            heroTag: 'new',
            onPressed: () => _createGroup(context, ref),
            icon: const Icon(Icons.group_add_rounded),
            label: const Text('New group'),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onCreate;
  const _Empty({required this.onCreate});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.house_rounded, size: 72, color: cs.primary),
            const SizedBox(height: 16),
            Text('No groups yet', style: t.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Create a group for your flat, then let friends join by scanning '
              'its QR code. Or join a friend\'s group with the scan button.',
              textAlign: TextAlign.center,
              style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupCard extends ConsumerWidget {
  final GroupKey group;
  const _GroupCard({required this.group});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(groupProvider(group.groupId)).value;
    final deviceId = ref.watch(storeProvider).deviceId;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    var subtitle = 'Waiting for first sync…';
    var mine = 0;
    if (data != null) {
      final me = data.me(deviceId);
      mine = me == null ? 0 : (netBalances(data)[me.id] ?? 0);
      subtitle = mine > 0
          ? 'You are owed ${money(mine)}'
          : mine < 0
          ? 'You owe ${money(-mine)}'
          : 'All settled up';
    }
    return Card(
      color: cs.surfaceContainerHigh,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => GroupScreen(groupId: group.groupId),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.home_work_rounded,
                  color: cs.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data?.name ?? group.name,
                      style: t.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: t.bodyMedium?.copyWith(
                        color: balanceColor(context, mine),
                      ),
                    ),
                  ],
                ),
              ),
              if (data != null)
                Text(
                  '${data.members.length} 👤',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

/// Simple one-field dialog. Returns trimmed text or null if cancelled.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String label,
  String? hint,
  String initial = '',
}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(labelText: label, hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, c.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
