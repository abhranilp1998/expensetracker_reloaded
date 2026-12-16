import 'package:drift/native.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:expensetracker_reloaded/data/db/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'v2 -> v3 backfills categories without altering review, deleted or sync data',
    () async {
      final raw = sqlite3.openInMemory();
      raw.execute('''
      CREATE TABLE transactions (id TEXT NOT NULL PRIMARY KEY, amount_minor INTEGER NOT NULL,
        type TEXT NOT NULL, source TEXT NOT NULL, occurred_at INTEGER NOT NULL,
        raw_body TEXT, sender TEXT, merchant TEXT, note TEXT, dedupe_hash TEXT NOT NULL UNIQUE,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0, sync_status TEXT NOT NULL DEFAULT 'pending',
        schema_version INTEGER NOT NULL DEFAULT 1, status TEXT NOT NULL DEFAULT 'confirmed',
        template_key TEXT, confidence REAL);
      CREATE TABLE learned_rules (id TEXT NOT NULL PRIMARY KEY, template_key TEXT NOT NULL UNIQUE,
        sender TEXT NOT NULL, action TEXT NOT NULL, sample TEXT, created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL DEFAULT 'pending');
      INSERT INTO learned_rules (id,template_key,sender,action,created_at,updated_at)
        VALUES ('rule','template','BANK','debit',10,20);
      INSERT INTO transactions
        (id,amount_minor,type,source,occurred_at,merchant,dedupe_hash,created_at,updated_at,
         status,template_key,confidence,sync_status)
        VALUES ('a',25000,'debit','sms',100,'Swiggy','hash-a',10,20,'review','template',0.6,'synced');
      INSERT INTO transactions
        (id,amount_minor,type,source,occurred_at,merchant,dedupe_hash,created_at,updated_at,deleted)
        VALUES ('b',40000,'credit','sms',200,'Uber','hash-b',30,40,1);
      PRAGMA user_version = 2;
    ''');
      final db = AppDatabase(NativeDatabase.opened(raw));
      addTearDown(db.close);
      final rows = await (db.select(
        db.transactions,
      )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
      expect(rows[0].category, 'food');
      expect(rows[1].category, 'transport');
      expect(rows[0].categoryOrigin, 'recognized');
      expect(rows[0].status, 'review');
      expect(rows[0].templateKey, 'template');
      expect(rows[0].confidence, 0.6);
      expect(rows[0].syncStatus, 'synced');
      expect(rows[0].updatedAt, 20);
      expect(rows[0].amountMinor, 25000);
      expect(rows[0].dedupeHash, 'hash-a');
      expect(rows[1].deleted, isTrue);
      expect(rows[1].type, 'credit');
      expect((await db.select(db.learnedRules).get()).single.action, 'debit');
      expect(await db.select(db.categoryRules).get(), isEmpty);
    },
  );

  test('v1 -> v3 adds review and categories, keeps rows', () async {
    final raw = sqlite3.openInMemory();
    raw.execute('''
      CREATE TABLE transactions (id TEXT NOT NULL PRIMARY KEY, amount_minor INTEGER NOT NULL,
        type TEXT NOT NULL, source TEXT NOT NULL, occurred_at INTEGER NOT NULL,
        raw_body TEXT, sender TEXT, merchant TEXT, note TEXT, dedupe_hash TEXT NOT NULL UNIQUE,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0, sync_status TEXT NOT NULL DEFAULT 'pending',
        schema_version INTEGER NOT NULL DEFAULT 1);
      INSERT INTO transactions (id, amount_minor, type, source, occurred_at, dedupe_hash, created_at, updated_at)
        VALUES ('a', 100, 'debit', 'manual', 0, 'h', 0, 0);
      PRAGMA user_version = 1;
    ''');
    final db = AppDatabase(NativeDatabase.opened(raw));
    final rows = await db.select(db.transactions).get();
    expect(rows.single.status, 'confirmed');
    expect(await db.select(db.learnedRules).get(), isEmpty);
    final cols = await db.customSelect('PRAGMA table_info(transactions)').get();
    expect(
      cols.map((c) => c.data['name']),
      containsAll([
        'status',
        'template_key',
        'confidence',
        'category',
        'category_origin',
      ]),
    );
    expect(rows.single.category, 'other');
    expect(rows.single.categoryOrigin, 'fallback');
    expect(await db.select(db.categoryRules).get(), isEmpty);
    expect(db.schemaVersion, 3);
    await db.close();
  });
}
