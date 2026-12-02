import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../domain/models.dart';
import '../domain/split.dart';
import '../providers.dart';
import 'group_screen.dart' show confirm;

/// Add or edit an expense.
class ExpenseScreen extends ConsumerStatefulWidget {
  final String groupId;
  final Expense? existing;
  const ExpenseScreen({super.key, required this.groupId, this.existing});

  @override
  ConsumerState<ExpenseScreen> createState() => _ExpenseScreenState();
}

class _ExpenseScreenState extends ConsumerState<ExpenseScreen> {
  final title = TextEditingController();
  final amount = TextEditingController();
  final note = TextEditingController();
  String? payerId;
  DateTime date = DateTime.now();
  String category = 'Groceries';
  SplitType type = SplitType.equal;
  final included = <String>{};
  final fields = <String, TextEditingController>{};
  bool _initialized = false;
  String? _amountError;
  String _initialState = '';
  bool _saved = false;

  /// Everything the user can change, to detect unsaved edits.
  String _state() => [
    title.text,
    amount.text,
    note.text,
    payerId,
    date,
    category,
    type,
    (included.toList()..sort()).join(','),
    for (final id in included) fields[id]?.text,
  ].join('|');

  void _init(GroupData g) {
    if (_initialized) return;
    _initialized = true;
    final e = widget.existing;
    final me = g.me(ref.read(storeProvider).deviceId);
    for (final m in g.members) {
      fields[m.id] = TextEditingController()..addListener(_refresh);
    }
    if (e == null) {
      payerId = me?.id ?? g.members.firstOrNull?.id;
      included.addAll(g.members.map((m) => m.id));
      _initialState = _state();
      return;
    }
    title.text = e.title;
    amount.text = paiseToInput(e.amount);
    note.text = e.note;
    payerId = e.payerId;
    date = e.date;
    category = e.category;
    type = e.splitType;
    included.addAll(e.inputs.keys);
    e.inputs.forEach((id, v) {
      final c = fields[id] ??= TextEditingController()..addListener(_refresh);
      c.text = switch (type) {
        SplitType.exact || SplitType.percent => paiseToInput(v),
        SplitType.shares => '$v',
        SplitType.equal => '',
      };
    });
    _initialState = _state();
  }

  void _refresh() => setState(() {});

  @override
  void initState() {
    super.initState();
    amount.addListener(_refresh);
  }

  @override
  void dispose() {
    for (final c in [title, amount, note, ...fields.values]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Turns the per-member fields into split inputs; null + message if invalid.
  (Map<String, int>?, String?) _inputs() {
    final out = <String, int>{};
    for (final id in included) {
      final text = fields[id]?.text ?? '';
      switch (type) {
        case SplitType.equal:
          out[id] = 0;
        case SplitType.exact:
          out[id] = text.trim().isEmpty ? 0 : (parsePaise(text) ?? -1);
        case SplitType.percent:
          out[id] = text.trim().isEmpty ? 0 : (parseHundredths(text) ?? -1);
        case SplitType.shares:
          out[id] = text.trim().isEmpty ? 0 : (int.tryParse(text.trim()) ?? -1);
      }
      if (out[id]! < 0) return (null, 'Check the value for each person');
    }
    return (out, null);
  }

  (Map<String, int>?, String?) _preview() {
    final total = parsePaise(amount.text);
    if (total == null || total <= 0) return (null, null);
    final (inputs, err) = _inputs();
    if (inputs == null) return (null, err);
    try {
      return (computeSplit(type, total, inputs), null);
    } on SplitError catch (e) {
      return (null, e.message);
    }
  }

  Future<void> _save(GroupData g) async {
    final total = parsePaise(amount.text);
    if (total == null || total <= 0) {
      setState(() => _amountError = 'Enter an amount');
      return;
    }
    final (shares, err) = _preview();
    if (shares == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(err ?? 'Check the split')));
      return;
    }
    final (inputs, _) = _inputs();
    final t = title.text.trim();
    await ref
        .read(storeProvider)
        .saveExpense(
          g.id,
          Expense(
            id: widget.existing?.id ?? '',
            title: t.isEmpty ? category : t,
            amount: total,
            payerId: payerId!,
            category: category,
            date: date,
            splitType: type,
            inputs: inputs!,
            shares: shares,
            note: note.text.trim(),
          ),
        );
    _saved = true;
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final g = ref.watch(groupProvider(widget.groupId)).value;
    if (g == null) return const Scaffold();
    _init(g);
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final (shares, error) = _preview();
    // Members removed since this expense was made still show if included.
    final people = [
      ...g.members,
      ...g.formerMembers.where((m) => included.contains(m.id)),
    ];

    return PopScope(
      canPop: _saved || _state() == _initialState,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await confirm(
          context,
          title: 'Discard changes?',
          body: "This expense hasn't been saved.",
          action: 'Discard',
        );
        if (discard && context.mounted) {
          setState(() => _saved = true);
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.existing == null ? 'Add expense' : 'Edit expense'),
          actions: [
            if (widget.existing != null)
              IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  final ok = await confirm(
                    context,
                    title: 'Delete this expense?',
                    body:
                        'It will be removed from everyone\'s phone on next sync.',
                    action: 'Delete',
                  );
                  if (!ok) return;
                  _saved = true;
                  await ref
                      .read(storeProvider)
                      .deleteExpense(g.id, widget.existing!.id);
                  if (context.mounted) Navigator.pop(context);
                },
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          children: [
            TextField(
              controller: amount,
              autofocus: widget.existing == null,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '₹ ',
                errorText: _amountError,
              ),
              onChanged: (_) => _amountError = null,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: title,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'What was it for?',
                hintText: 'Milk, electricity bill…',
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in categories)
                  ChoiceChip(
                    avatar: Icon(
                      categoryIcon(c),
                      size: 18,
                      color: c == category ? null : categoryColor(c),
                    ),
                    label: Text(c),
                    selected: c == category,
                    onSelected: (_) => setState(() => category = c),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: payerId,
                    decoration: const InputDecoration(labelText: 'Paid by'),
                    items: [
                      for (final m in people)
                        DropdownMenuItem(value: m.id, child: Text(m.name)),
                    ],
                    onChanged: (v) => setState(() => payerId = v),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: date,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (d != null) {
                        setState(
                          () => date = DateTime(
                            d.year,
                            d.month,
                            d.day,
                            date.hour,
                            date.minute,
                          ),
                        );
                      }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: 'Date'),
                      child: Text(DateFormat('d MMM yyyy').format(date)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text('Split', style: t.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<SplitType>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: SplitType.equal, label: Text('Equal')),
                ButtonSegment(value: SplitType.exact, label: Text('₹')),
                ButtonSegment(value: SplitType.percent, label: Text('%')),
                ButtonSegment(value: SplitType.shares, label: Text('Shares')),
              ],
              selected: {type},
              onSelectionChanged: (s) => setState(() {
                type = s.first;
                for (final c in fields.values) {
                  c.text = type == SplitType.shares ? '1' : '';
                }
              }),
            ),
            const SizedBox(height: 4),
            Text(switch (type) {
              SplitType.equal => 'Tick who shares this expense.',
              SplitType.exact => 'Enter how much each person owes.',
              SplitType.percent =>
                'Enter each person\'s percentage (total 100).',
              SplitType.shares => 'E.g. 2 for someone who uses twice as much.',
            }, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 8),
            for (final m in people) _row(m, shares),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error,
                  style: t.bodyMedium?.copyWith(color: cs.error),
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              controller: note,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              onPressed: () => _save(g),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child: const Text('Save'),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(Member m, Map<String, int>? shares) {
    final on = included.contains(m.id);
    final share = shares?[m.id];
    final c = fields[m.id] ??= TextEditingController()..addListener(_refresh);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Checkbox(
            value: on,
            onChanged: (v) => setState(() {
              v == true ? included.add(m.id) : included.remove(m.id);
            }),
          ),
          MemberAvatar(m, radius: 16),
          const SizedBox(width: 10),
          Expanded(child: Text(m.name)),
          if (type != SplitType.equal && on)
            SizedBox(
              width: 96,
              child: TextField(
                controller: c,
                textAlign: TextAlign.right,
                textInputAction: TextInputAction.next,
                keyboardType: TextInputType.numberWithOptions(
                  decimal: type != SplitType.shares,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  prefixText: type == SplitType.exact ? '₹ ' : null,
                  suffixText: type == SplitType.percent
                      ? '%'
                      : type == SplitType.shares
                      ? '×'
                      : null,
                ),
              ),
            ),
          SizedBox(
            width: 84,
            child: Text(
              on && share != null ? money(share) : '',
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
