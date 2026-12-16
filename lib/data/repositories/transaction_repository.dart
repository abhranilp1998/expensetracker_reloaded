import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/sms/sms_template.dart';
import '../../domain/categories/transaction_category.dart';
import '../db/app_database.dart';

typedef Clock = DateTime Function();

/// Input DTO for inserting a transaction.
class NewTxn {
  final int amountMinor;
  final String type;
  final String source;
  final DateTime occurredAt;
  final String dedupeHash;
  final String? rawBody;
  final String? sender;
  final String? merchant;
  final String? note;
  final String status;
  final String? templateKey;
  final double? confidence;
  final TransactionCategory? category;

  const NewTxn({
    this.status = 'confirmed',
    this.templateKey,
    this.confidence,
    this.category,
    required this.amountMinor,
    required this.type,
    required this.source,
    required this.occurredAt,
    required this.dedupeHash,
    this.rawBody,
    this.sender,
    this.merchant,
    this.note,
  });
}

/// All DB access for transactions, review queue and learned rules.
class TransactionRepository {
  TransactionRepository(this._db, {Clock? clock, Uuid? uuid})
    : _clock = clock ?? DateTime.now,
      _uuid = uuid ?? const Uuid();

  final AppDatabase _db;
  final Clock _clock;
  final Uuid _uuid;

  int get _nowMs => _clock().toUtc().millisecondsSinceEpoch;

  TransactionsCompanion _companion(
    NewTxn t,
    Map<String, String> categoryRules,
  ) {
    final now = _nowMs;
    final match = recognizeCategory(
      merchant: t.merchant,
      manualNote: t.source == 'manual' ? t.note : null,
      override: t.category,
      merchantRules: categoryRules,
    );
    return TransactionsCompanion.insert(
      id: _uuid.v4(),
      amountMinor: t.amountMinor,
      type: t.type,
      source: t.source,
      occurredAt: t.occurredAt.toUtc().millisecondsSinceEpoch,
      dedupeHash: t.dedupeHash,
      rawBody: Value(t.rawBody),
      sender: Value(t.sender),
      merchant: Value(t.merchant),
      note: Value(t.note),
      status: Value(t.status),
      templateKey: Value(t.templateKey),
      confidence: Value(t.confidence),
      category: Value(match.category.name),
      categoryOrigin: Value(match.origin),
      createdAt: now,
      updatedAt: now,
    );
  }

  /// Returns true if inserted, false if the row already exists.
  ///
  /// Two duplicate checks (deleted rows count too, so an SMS the user
  /// ignored or deleted never comes back on a re-scan):
  /// 1. same [NewTxn.dedupeHash] (bank reference, or sender+amount+body+minute);
  /// 2. same stable SMS key: sender + exact timestamp + exact body.
  Future<bool> insert(NewTxn t) => _db.transaction(() async {
    final sameHash =
        await (_db.select(_db.transactions)
              ..where((x) => x.dedupeHash.equals(t.dedupeHash))
              ..limit(1))
            .getSingleOrNull();
    if (sameHash != null) return false;
    if (t.rawBody != null && t.sender != null) {
      final sameSms =
          await (_db.select(_db.transactions)
                ..where(
                  (x) =>
                      x.sender.equals(t.sender!) &
                      x.occurredAt.equals(
                        t.occurredAt.toUtc().millisecondsSinceEpoch,
                      ) &
                      x.rawBody.equals(t.rawBody!),
                )
                ..limit(1))
              .getSingleOrNull();
      if (sameSms != null) return false;
    }
    await _db
        .into(_db.transactions)
        .insert(_companion(t, await activeCategoryRules()));
    return true;
  });

  /// Bulk insert ignoring duplicates. Returns the number of new rows.
  Future<int> insertAll(Iterable<NewTxn> items) async {
    final before = await count(includeDeleted: true);
    final rules = await activeCategoryRules();
    await _db.batch((b) {
      b.insertAll(
        _db.transactions,
        items.map((t) => _companion(t, rules)).toList(),
        mode: InsertMode.insertOrIgnore,
      );
    });
    return await count(includeDeleted: true) - before;
  }

  Future<int> count({bool includeDeleted = false}) async {
    final c = _db.transactions.id.count();
    final q = _db.selectOnly(_db.transactions)..addColumns([c]);
    if (!includeDeleted) q.where(_db.transactions.deleted.equals(false));
    return (await q.getSingle()).read(c) ?? 0;
  }

  SimpleSelectStatement<$TransactionsTable, TxnRow> _range(
    DateTime from,
    DateTime to,
  ) {
    final f = from.toUtc().millisecondsSinceEpoch;
    final t = to.toUtc().millisecondsSinceEpoch;
    return _db.select(_db.transactions)
      ..where(
        (x) =>
            x.deleted.equals(false) &
            x.status.equals('confirmed') &
            x.occurredAt.isBiggerOrEqualValue(f) &
            x.occurredAt.isSmallerThanValue(t),
      )
      ..orderBy([(x) => OrderingTerm.desc(x.occurredAt)]);
  }

  /// Non-deleted rows with from <= occurredAt < to, newest first.
  Stream<List<TxnRow>> watchRange(DateTime from, DateTime to) =>
      _range(from, to).watch();

  Future<List<TxnRow>> getRange(DateTime from, DateTime to) =>
      _range(from, to).get();

  Stream<List<TxnRow>> watchAll() =>
      (_db.select(_db.transactions)
            ..where(
              (x) => x.deleted.equals(false) & x.status.equals('confirmed'),
            )
            ..orderBy([(x) => OrderingTerm.desc(x.occurredAt)]))
          .watch();

  Future<void> softDelete(String id) =>
      (_db.update(_db.transactions)..where((x) => x.id.equals(id))).write(
        TransactionsCompanion(
          deleted: const Value(true),
          updatedAt: Value(_nowMs),
          syncStatus: const Value('pending'),
        ),
      );

  Future<void> updateTxn(
    String id, {
    int? amountMinor,
    String? type,
    String? note,
    String? merchant,
  }) => _db.transaction(() async {
    final row = await byId(id);
    if (row == null || row.deleted) return;
    final match = recognizeCategory(
      merchant: merchant ?? row.merchant,
      manualNote: row.source == 'manual' ? (note ?? row.note) : null,
      override: row.categoryOrigin == 'user'
          ? TransactionCategory.fromId(row.category)
          : null,
      merchantRules: await activeCategoryRules(),
    );
    await (_db.update(_db.transactions)..where((x) => x.id.equals(id))).write(
      TransactionsCompanion(
        amountMinor: Value.absentIfNull(amountMinor),
        type: Value.absentIfNull(type),
        note: Value.absentIfNull(note),
        merchant: Value.absentIfNull(merchant),
        category: Value(match.category.name),
        categoryOrigin: Value(match.origin),
        updatedAt: Value(_nowMs),
        syncStatus: const Value('pending'),
      ),
    );
  });

  Future<TxnRow?> byId(String id) => (_db.select(
    _db.transactions,
  )..where((x) => x.id.equals(id))).getSingleOrNull();

  Future<TxnRow?> byDedupeHash(String hash) => (_db.select(
    _db.transactions,
  )..where((x) => x.dedupeHash.equals(hash))).getSingleOrNull();

  /// Edits a transaction from the edit sheet. Unlike [updateTxn], a null
  /// [note] clears the note. Totals update via the watch streams.
  Future<void> editTxn(
    String id, {
    required int amountMinor,
    required String type,
    String? note,
    TransactionCategory? category,
    bool autoCategory = false,
    bool rememberCategory = false,
  }) => _db.transaction(() async {
    final row = await byId(id);
    if (row == null || row.deleted) return;
    final key = merchantCategoryKey(row.merchant);
    if (rememberCategory && key.isNotEmpty) {
      if (category == null) {
        await deleteCategoryRule(key);
      } else {
        await saveCategoryRule(key, category);
      }
    }
    final match = recognizeCategory(
      merchant: row.merchant,
      manualNote: row.source == 'manual' ? note : null,
      override:
          category ??
          (!autoCategory && row.categoryOrigin == 'user'
              ? TransactionCategory.fromId(row.category)
              : null),
      merchantRules: await activeCategoryRules(),
    );
    await (_db.update(_db.transactions)..where((x) => x.id.equals(id))).write(
      TransactionsCompanion(
        amountMinor: Value(amountMinor),
        type: Value(type),
        note: Value(note),
        category: Value(match.category.name),
        categoryOrigin: Value(match.origin),
        updatedAt: Value(_nowMs),
        syncStatus: const Value('pending'),
      ),
    );
  });

  /// Manually entered transaction. Pass [amountMinor] (exact paise) when you
  /// have it; [amount] in rupees is kept for older callers.
  Future<bool> addManual({
    double? amount,
    int? amountMinor,
    String type = 'debit',
    String? note,
    DateTime? at,
    TransactionCategory? category,
  }) {
    assert(amount != null || amountMinor != null, 'amount required');
    final when = at ?? _clock();
    final minor = amountMinor ?? (amount! * 100).round();
    return insert(
      NewTxn(
        amountMinor: minor,
        type: type,
        source: 'manual',
        occurredAt: when,
        note: note,
        category: category,
        dedupeHash: 'manual:${_uuid.v4()}',
      ),
    );
  }

  /// Soft-deletes every transaction (sync-friendly reset).
  Future<void> softDeleteAll() =>
      (_db.update(
        _db.transactions,
      )..where((x) => x.deleted.equals(false))).write(
        TransactionsCompanion(
          deleted: const Value(true),
          updatedAt: Value(_nowMs),
          syncStatus: const Value('pending'),
        ),
      );

  // ---- Review queue -------------------------------------------------------

  Stream<List<TxnRow>> watchReviewQueue() =>
      (_db.select(_db.transactions)
            ..where((x) => x.deleted.equals(false) & x.status.equals('review'))
            ..orderBy([(x) => OrderingTerm.desc(x.occurredAt)]))
          .watch();

  Future<List<TxnRow>> reviewQueue() => (_db.select(
    _db.transactions,
  )..where((x) => x.deleted.equals(false) & x.status.equals('review'))).get();

  /// Applies the user's decision to [id] and every other queued row with the
  /// same template, and stores it as a rule for future SMS.
  /// [action] is 'debit' | 'credit' | 'ignore'. Returns rows resolved.
  Future<int> resolveReview(String id, String action) => _db.transaction(
    () async {
      final row = await byId(id);
      if (row == null) return 0;
      final key = row.templateKey;
      if (key != null) {
        await upsertRule(
          templateKey: key,
          sender: row.sender ?? '',
          action: action,
          sample: row.rawBody == null ? null : normalizeTemplate(row.rawBody!),
        );
      }
      final targets = key == null
          ? [row]
          : await (_db.select(_db.transactions)..where(
                  (x) =>
                      x.deleted.equals(false) &
                      x.status.equals('review') &
                      x.templateKey.equals(key),
                ))
                .get();
      for (final t in targets) {
        await (_db.update(
          _db.transactions,
        )..where((x) => x.id.equals(t.id))).write(
          TransactionsCompanion(
            status: const Value('confirmed'),
            type: action == 'ignore' ? const Value.absent() : Value(action),
            deleted: Value(action == 'ignore'),
            updatedAt: Value(_nowMs),
            syncStatus: const Value('pending'),
          ),
        );
      }
      return targets.length;
    },
  );

  // ---- Learned rules ------------------------------------------------------

  Future<Map<String, String>> activeCategoryRules() async {
    final rows = await _db.select(_db.categoryRules).get();
    return {for (final row in rows) row.merchantKey: row.category};
  }

  Future<void> saveCategoryRule(
    String merchant,
    TransactionCategory category,
  ) async {
    final key = merchantCategoryKey(merchant);
    if (key.isEmpty) {
      throw ArgumentError.value(merchant, 'merchant', 'Merchant required');
    }
    await _db
        .into(_db.categoryRules)
        .insertOnConflictUpdate(
          CategoryRulesCompanion.insert(
            merchantKey: key,
            category: category.name,
            updatedAt: _nowMs,
          ),
        );
  }

  Future<void> deleteCategoryRule(String merchant) async {
    final key = merchantCategoryKey(merchant);
    await (_db.delete(
      _db.categoryRules,
    )..where((r) => r.merchantKey.equals(key))).go();
  }

  Future<void> upsertRule({
    required String templateKey,
    required String sender,
    required String action,
    String? sample,
  }) async {
    final now = _nowMs;
    final existing = await (_db.select(
      _db.learnedRules,
    )..where((r) => r.templateKey.equals(templateKey))).getSingleOrNull();
    if (existing == null) {
      await _db
          .into(_db.learnedRules)
          .insert(
            LearnedRulesCompanion.insert(
              id: _uuid.v4(),
              templateKey: templateKey,
              sender: sender,
              action: action,
              sample: Value(sample),
              createdAt: now,
              updatedAt: now,
            ),
          );
    } else {
      await (_db.update(
        _db.learnedRules,
      )..where((r) => r.id.equals(existing.id))).write(
        LearnedRulesCompanion(
          action: Value(action),
          sample: sample == null ? const Value.absent() : Value(sample),
          deleted: const Value(false),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
    }
  }

  Future<Map<String, String>> activeRules() async {
    final rows = await (_db.select(
      _db.learnedRules,
    )..where((r) => r.deleted.equals(false))).get();
    return {for (final r in rows) r.templateKey: r.action};
  }

  Stream<List<RuleRow>> watchRules() =>
      (_db.select(_db.learnedRules)
            ..where((r) => r.deleted.equals(false))
            ..orderBy([(r) => OrderingTerm.desc(r.updatedAt)]))
          .watch();

  Future<void> deleteRule(String id) =>
      (_db.update(_db.learnedRules)..where((r) => r.id.equals(id))).write(
        LearnedRulesCompanion(
          deleted: const Value(true),
          updatedAt: Value(_nowMs),
          syncStatus: const Value('pending'),
        ),
      );
}
