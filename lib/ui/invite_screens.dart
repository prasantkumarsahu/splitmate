import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../data/store.dart';
import '../providers.dart';
import 'group_screen.dart';

/// Shows the group's invite as a QR code and as text to copy.
class InviteScreen extends ConsumerWidget {
  final String groupId;
  const InviteScreen({super.key, required this.groupId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Invite friends')),
      body: FutureBuilder(
        future: store.groupKey(groupId),
        builder: (context, snap) {
          final k = snap.data;
          if (k == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final code = Invite(k.groupId, k.secret, k.name).encode();
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(k.name, style: t.headlineSmall, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                'Ask your friend to open SplitMate, tap the scan button on the home '
                'screen and point it here. After that, your phones sync on their own '
                'whenever you\'re on the same Wi‑Fi.',
                textAlign: TextAlign.center,
                style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: QrImageView(data: code, size: 240),
                ),
              ),
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Invite code copied. Send it to your friend.',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copy invite code'),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'The code contains the group\'s secret key. Share it only with '
                      'people in this group.',
                      style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Scan a friend's QR, or paste their invite code.
class JoinScreen extends ConsumerStatefulWidget {
  const JoinScreen({super.key});

  @override
  ConsumerState<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends ConsumerState<JoinScreen> {
  final _code = TextEditingController();
  bool _busy = false;

  Future<void> _join(String text) async {
    if (_busy) return;
    final invite = Invite.decode(text);
    if (invite == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That isn\'t a SplitMate invite.')),
      );
      return;
    }
    setState(() => _busy = true);
    final store = ref.read(storeProvider);
    await store.joinGroup(invite, ref.read(myNameProvider).value ?? 'Me');
    ref.read(syncProvider).syncNow();
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => GroupScreen(groupId: invite.groupId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Join a group')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileScanner(
                    onDetect: (capture) {
                      for (final b in capture.barcodes) {
                        final v = b.rawValue;
                        if (v != null && Invite.decode(v) != null) {
                          _join(v);
                          return;
                        }
                      }
                    },
                    errorBuilder: (context, error) => ColoredBox(
                      color: cs.surfaceContainerHighest,
                      child: const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Camera not available. Paste the invite code below.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: Center(
                      child: Container(
                        width: 220,
                        height: 220,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white, width: 3),
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Or paste an invite code',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _code,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(hintText: 'splitmate:…'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : () => _join(_code.text),
            child: Text(_busy ? 'Joining…' : 'Join group'),
          ),
        ],
      ),
    );
  }
}
