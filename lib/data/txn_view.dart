import 'package:intl/intl.dart';

import 'db/app_database.dart';

/// Map shape the legacy list widgets render (amount in rupees, local ISO time).
Map<String, dynamic> txnToMap(TxnRow r) => {
  'id': r.id,
  'amount': r.amountMinor / 100,
  'amountMinor': r.amountMinor,
  'type': r.type,
  'time': DateTime.fromMillisecondsSinceEpoch(r.occurredAt).toIso8601String(),
  'message': txnTitle(r),
  'merchant': r.merchant ?? '',
  'note': r.note ?? '',
  'sender': r.sender ?? '',
  'category': r.category,
  'categoryOrigin': r.categoryOrigin,
  'status': r.status,
};

/// Case-insensitive match on merchant, note, sender, message or amount.
bool txnMatchesSearch(Map<String, dynamic> t, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final amount = t['amount'];
  final amountStrs = <String>[
    amount.toString(),
    if (amount is num) amount.toStringAsFixed(2),
    if (amount is num && amount == amount.roundToDouble())
      amount.toInt().toString(),
  ];
  final fields = [
    t['merchant'],
    t['note'],
    t['sender'],
    t['message'],
  ].map((e) => (e ?? '').toString().toLowerCase());
  return fields.any((f) => f.contains(q)) ||
      amountStrs.any((a) => a.contains(q));
}

/// Oldest first, matching the legacy list order.
List<Map<String, dynamic>> txnMaps(List<TxnRow> newestFirst) =>
    newestFirst.reversed.map(txnToMap).toList();

/// Row title: note, else merchant, else SMS body, else "Expense"/"Income".
/// Never blank (blank-title rows looked broken, bug #17).
String txnTitle(TxnRow r) {
  for (final v in [r.note, r.merchant, r.rawBody]) {
    if (v != null && v.trim().isNotEmpty) return v.trim();
  }
  return r.type == 'credit' ? 'Income' : 'Expense';
}

/// Time label for a row. With [withDate], older rows get a day prefix:
/// "11:26 PM", "Yesterday, 11:26 PM", "28 Oct, 11:26 PM".
String txnTimeLabel(DateTime t, {bool withDate = false, DateTime? now}) {
  final time = DateFormat('hh:mm a').format(t);
  if (!withDate) return time;
  final n = now ?? DateTime.now();
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(n.year, n.month, n.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return time;
  if (diff == 1) return 'Yesterday, $time';
  final fmt = t.year == n.year ? 'd MMM' : 'd MMM yyyy';
  return '${DateFormat(fmt).format(t)}, $time';
}
