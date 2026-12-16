import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'tables.dart';
import '../../domain/categories/transaction_category.dart';

part 'app_database.g.dart';

/// Drift database (SQLite file on device) with schema migrations.
@DriftDatabase(tables: [Transactions, LearnedRules, CategoryRules])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  static QueryExecutor _open() => driftDatabase(
    name: 'ledgerly',
    // Background SMS isolate and UI share the file; drift_flutter enables WAL.
    native: const DriftNativeOptions(shareAcrossIsolates: true),
  );

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_txn_occurred ON transactions (occurred_at)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_txn_deleted ON transactions (deleted)',
      );
    },
    // Roll back schema changes and the backfill together if an upgrade fails.
    onUpgrade: (m, from, to) => transaction(() async {
      if (from < 2) {
        await m.addColumn(transactions, transactions.status);
        await m.addColumn(transactions, transactions.templateKey);
        await m.addColumn(transactions, transactions.confidence);
        await m.createTable(learnedRules);
      }
      if (from < 3) {
        await m.addColumn(transactions, transactions.category);
        await m.addColumn(transactions, transactions.categoryOrigin);
        await m.createTable(categoryRules);
        // Bounded batches preserve IDs, dedupe keys, amounts and sync metadata.
        String? after;
        while (true) {
          final rows = await customSelect(
            'SELECT id, merchant, note, source FROM transactions '
            '${after == null ? '' : 'WHERE id > ? '}ORDER BY id LIMIT 250',
            variables: after == null ? [] : [Variable.withString(after)],
          ).get();
          if (rows.isEmpty) break;
          for (final row in rows) {
            final match = recognizeCategory(
              merchant: row.readNullable<String>('merchant'),
              manualNote: row.read<String>('source') == 'manual'
                  ? row.readNullable<String>('note')
                  : null,
            );
            await customStatement(
              'UPDATE transactions SET category = ?, category_origin = ? WHERE id = ?',
              [match.category.name, match.origin, row.read<String>('id')],
            );
          }
          after = rows.last.read<String>('id');
        }
      }
    }),
  );
}
