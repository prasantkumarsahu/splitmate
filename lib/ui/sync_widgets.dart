import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../sync/sync_service.dart';

String ago(DateTime? t) {
  if (t == null) return 'never';
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// App-bar chip: how many friends' phones are nearby; tap for details.
class SyncChip extends ConsumerWidget {
  const SyncChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final n = sync.peers.length;
        final (icon, label, color) = switch (sync.phase) {
          SyncPhase.offline => (
            Icons.wifi_off_rounded,
            'Offline',
            cs.onSurfaceVariant,
          ),
          SyncPhase.syncing => (Icons.sync_rounded, 'Syncing', cs.primary),
          SyncPhase.idle when n == 0 => (
            Icons.wifi_find_rounded,
            'Looking',
            cs.onSurfaceVariant,
          ),
          SyncPhase.idle => (Icons.devices_rounded, '$n nearby', owedColor),
        };
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            avatar: Icon(icon, size: 18, color: color),
            label: Text(label),
            visualDensity: VisualDensity.compact,
            onPressed: () => showModalBottomSheet(
              context: context,
              showDragHandle: true,
              builder: (_) => const SyncSheet(),
            ),
          ),
        );
      },
    );
  }
}

class SyncSheet extends ConsumerWidget {
  const SyncSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final t = Theme.of(context).textTheme;
        final cs = Theme.of(context).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Wi‑Fi sync', style: t.titleLarge),
                const SizedBox(height: 4),
                Text(
                  'Phones with SplitMate open on the same Wi‑Fi find each other '
                  'and swap changes automatically. Last sync: ${ago(sync.lastSync)}.',
                  style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
                if (sync.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    sync.error!,
                    style: t.bodySmall?.copyWith(color: cs.error),
                  ),
                ],
                const SizedBox(height: 12),
                if (sync.peers.isEmpty)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.wifi_find_rounded),
                    title: const Text('No phones found yet'),
                    subtitle: const Text(
                      'Make sure your friend has the app open and is on the same Wi‑Fi.',
                    ),
                  )
                else
                  for (final p in sync.peers.values)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.smartphone_rounded),
                      title: Text(p.name),
                      subtitle: Text(
                        p.lastError ?? 'Synced ${ago(p.lastSynced)}',
                      ),
                      trailing: p.lastError == null
                          ? const Icon(Icons.check_circle, color: owedColor)
                          : Icon(Icons.error_outline, color: cs.error),
                    ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: sync.phase == SyncPhase.syncing
                        ? null
                        : () async {
                            if (sync.phase == SyncPhase.offline) {
                              await sync.start();
                            }
                            await sync.syncNow();
                          },
                    icon: const Icon(Icons.sync_rounded),
                    label: Text(
                      sync.phase == SyncPhase.syncing ? 'Syncing…' : 'Sync now',
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
