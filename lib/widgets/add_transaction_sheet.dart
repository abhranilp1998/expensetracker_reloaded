import 'package:flutter/material.dart';

import 'package:expensetracker_reloaded/utils/money.dart';
import 'package:expensetracker_reloaded/services/app_settings.dart';
import '../domain/categories/transaction_category.dart';
import '../theme/transaction_palette.dart';

/// Result of the manual-entry sheet.
class ManualEntry {
  const ManualEntry({
    required this.amountMinor,
    required this.type,
    this.note,
    this.category,
    this.rememberCategory = false,
  });

  /// Exact amount in minor units (paise). Use this for storage.
  final int amountMinor;

  /// Major units, for display/legacy callers only.
  double get amount => amountMinor / 100;
  final String type; // 'debit' | 'credit'
  final String? note;

  /// Null means automatic recognition, including any saved merchant rule.
  final TransactionCategory? category;
  final bool rememberCategory;
}

/// Bottom sheet for entering a transaction by hand.
/// Pass [initial] to edit an existing transaction (title becomes "Edit").
Future<ManualEntry?> showAddTransactionSheet(
  BuildContext context, {
  ManualEntry? initial,
  String? merchant,
}) {
  return showModalBottomSheet<ManualEntry>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _AddTransactionSheet(initial: initial, merchant: merchant),
  );
}

class _AddTransactionSheet extends StatefulWidget {
  const _AddTransactionSheet({this.initial, this.merchant});
  final ManualEntry? initial;
  final String? merchant;

  @override
  State<_AddTransactionSheet> createState() => _AddTransactionSheetState();
}

class _AddTransactionSheetState extends State<_AddTransactionSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _type = 'debit';
  String? _error;
  TransactionCategory? _category;
  bool _rememberCategory = false;

  bool get _editing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      _amount.text = (i.amountMinor / 100).toStringAsFixed(2);
      _note.text = i.note ?? '';
      _type = i.type;
      _category = i.category;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    // Close the keyboard first so the tap is never swallowed by focus changes.
    FocusManager.instance.primaryFocus?.unfocus();
    final parsed = parseMoneyInput(_amount.text);
    if (!parsed.isValid) {
      setState(() => _error = parsed.error);
      return;
    }
    Haptics.tap();
    final note = _note.text.trim();
    Navigator.of(context).pop(
      ManualEntry(
        amountMinor: parsed.minor!,
        type: _type,
        note: note.isEmpty ? null : note,
        category: _category,
        rememberCategory: _rememberCategory,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _editing ? 'Edit transaction' : 'Add transaction',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'debit', label: Text('Expense')),
                ButtonSegment(value: 'credit', label: Text('Income')),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('amountField'),
              controller: _amount,
              autofocus: !_editing,
              inputFormatters: [MoneyInputFormatter()],
              // Clear a stale error as soon as the user edits the amount.
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Amount (${Money.symbol.trim()})',
                errorText: _error,
              ),
            ),
            TextField(
              controller: _note,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('categoryField'),
              initialValue: _category?.name ?? 'automatic',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                const DropdownMenuItem(
                  value: 'automatic',
                  child: Text('Automatic'),
                ),
                for (final category in TransactionCategory.values)
                  DropdownMenuItem(
                    value: category.name,
                    child: Row(
                      children: [
                        Icon(
                          TransactionPalette.icon(category),
                          size: 18,
                          color: TransactionPalette.accent(
                            category,
                            Theme.of(context).brightness,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(category.label),
                      ],
                    ),
                  ),
              ],
              onChanged: (value) => setState(() {
                _category = value == 'automatic'
                    ? null
                    : TransactionCategory.fromId(value);
              }),
            ),
            if (merchantCategoryKey(widget.merchant).isNotEmpty)
              CheckboxListTile(
                key: const Key('rememberCategory'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _category == null
                      ? 'Reset saved category for this merchant'
                      : 'Use this category for future transactions from this merchant',
                ),
                subtitle: Text(widget.merchant!),
                value: _rememberCategory,
                onChanged: (value) =>
                    setState(() => _rememberCategory = value ?? false),
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('saveTxn'),
              onPressed: _submit,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
