import 'dart:io';

import 'package:drift/native.dart';
import 'package:expensetracker_reloaded/data/db/app_database.dart';
import 'package:expensetracker_reloaded/data/repositories/transaction_repository.dart';
import 'package:expensetracker_reloaded/data/txn_view.dart';
import 'package:expensetracker_reloaded/domain/categories/transaction_category.dart';
import 'package:expensetracker_reloaded/domain/summary/insights.dart';
import 'package:expensetracker_reloaded/services/sms_ingest.dart';
import 'package:expensetracker_reloaded/domain/sms/sms_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final at = DateTime.utc(2026, 12, 14, 10);
  const sms =
      'Rs.250 debited from a/c XX12 to swiggy@icici UPI Ref No 428500009999';

  test('merchant extraction prefers counterparties over card/date boilerplate', () {
    const parser = SmsParser();
    for (final sample in {
      'Rs.250 debited on 12-10-26 to VPA swiggy@icici (UPI Ref No 428500009999).':
          'swiggy@icici',
      'Spent INR 799 on Axis Bank Card no. XX4321 at NETFLIX on 11-10-26.':
          'NETFLIX',
      'A/C X5678 debited by 450.0 on date 12Oct26 trf to ZOMATO Refno 428599887766.':
          'ZOMATO',
      'Rs 250 debited to श्री स्टोर UPI Ref No 428500009999': 'श्री स्टोर',
    }.entries) {
      expect(
        parser.extract(sample.key).merchant,
        sample.value,
        reason: sample.key,
      );
    }
    expect(
      parser.extract('Rs 10 credited to your account on 12-10-26.').merchant,
      isNull,
    );
  });

  test('bounded merchant matches, ambiguity and unknowns', () {
    for (final sample in {
      'SWIGGY@icici': TransactionCategory.food,
      'Swiggy Instamart': TransactionCategory.groceries,
      'Amazon India': TransactionCategory.shopping,
      'Uber': TransactionCategory.transport,
      'Airtel recharge': TransactionCategory.bills,
      'City Hospital': TransactionCategory.health,
      'Netflix': TransactionCategory.entertainment,
      'Jane Doe': TransactionCategory.other,
      'uberwealth': TransactionCategory.other,
      'Amazon hospital': TransactionCategory.other,
    }.entries) {
      expect(
        recognizeCategory(merchant: sample.key).category,
        sample.value,
        reason: sample.key,
      );
    }
    expect(
      recognizeCategory(merchant: 'Jane', manualNote: 'Swiggy').category,
      TransactionCategory.other,
    );
    expect(
      recognizeCategory(manualNote: 'Cafe lunch').category,
      TransactionCategory.food,
    );
    expect(merchantCategoryKey('  श्री-स्टोर  '), 'श्री स्टोर');
    expect(
      recognizeCategory(
        merchant: 'श्री स्टोर',
        merchantRules: {'श्री स्टोर': 'groceries'},
      ).category,
      TransactionCategory.groceries,
    );
    expect(
      TransactionCategory.fromId('future-category'),
      TransactionCategory.other,
    );
  });

  test('explicit Other and merchant preferences outrank suggestions', () {
    expect(
      recognizeCategory(
        merchant: 'Swiggy',
        override: TransactionCategory.other,
        merchantRules: {'swiggy': 'shopping'},
      ).origin,
      'user',
    );
    final rule = recognizeCategory(
      merchant: 'SWIGGY',
      merchantRules: {'swiggy': 'shopping'},
    );
    expect(rule.category, TransactionCategory.shopping);
    expect(rule.origin, 'rule');
    expect(
      recognizeCategory(merchantRules: {'': 'shopping'}).category,
      TransactionCategory.other,
    );
    expect(
      recognizeCategory(
        merchant: 'Uber',
        merchantRules: {'uber': 'invalid'},
      ).category,
      TransactionCategory.transport,
    );
  });

  group('persistence and live/import integration', () {
    late AppDatabase db;
    late TransactionRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = TransactionRepository(db, clock: () => at);
    });
    tearDown(() => db.close());

    test(
      'Unicode merchant preference is applied to a newly ingested SMS',
      () async {
        await repo.saveCategoryRule(
          'श्री स्टोर',
          TransactionCategory.groceries,
        );
        final result = await ingestSms(
          repo,
          body: sms.replaceAll('swiggy@icici', 'श्री स्टोर'),
          sender: 'VM-HDFCBK',
          receivedAt: at,
        );
        expect(result!.category, TransactionCategory.groceries);
      },
    );

    test(
      'bulk inserts share category matching and explicit overrides',
      () async {
        await repo.saveCategoryRule('Uber', TransactionCategory.shopping);
        await repo.insertAll([
          NewTxn(
            amountMinor: 100,
            type: 'debit',
            source: 'migrated',
            occurredAt: at,
            dedupeHash: 'bulk-1',
            merchant: 'Uber',
          ),
          NewTxn(
            amountMinor: 200,
            type: 'credit',
            source: 'manual',
            occurredAt: at,
            dedupeHash: 'bulk-2',
            note: 'Netflix',
            category: TransactionCategory.other,
          ),
        ]);
        expect((await repo.byDedupeHash('bulk-1'))!.category, 'shopping');
        expect((await repo.byDedupeHash('bulk-1'))!.categoryOrigin, 'rule');
        expect((await repo.byDedupeHash('bulk-2'))!.category, 'other');
        expect((await repo.byDedupeHash('bulk-2'))!.categoryOrigin, 'user');
      },
    );

    test(
      'live result, persisted row, shared view and insights agree; import dedupes',
      () async {
        final result = await ingestSms(
          repo,
          body: sms,
          sender: 'VM-HDFCBK',
          receivedAt: at,
        );
        final row = (await repo.getRange(
          DateTime(2020),
          DateTime(2030),
        )).single;
        expect(result!.category, TransactionCategory.food);
        expect(row.category, 'food');
        expect(row.categoryOrigin, 'recognized');
        expect(txnToMap(row)['category'], 'food');
        expect(categoryLabel(row), 'Food & dining');
        expect(
          await ingestSms(
            repo,
            body: sms,
            sender: 'VM-HDFCBK',
            receivedAt: at,
            source: 'import',
          ),
          isNull,
        );
        expect(await repo.count(), 1);
        expect(row.type, 'debit');
        expect(row.amountMinor, 25000);
      },
    );

    test(
      'corrections apply to one row; remembered preferences affect future merchants only',
      () async {
        await ingestSms(repo, body: sms, sender: 'VM-HDFCBK', receivedAt: at);
        final row = (await repo.getRange(
          DateTime(2020),
          DateTime(2030),
        )).single;
        await repo.editTxn(
          row.id,
          amountMinor: row.amountMinor,
          type: row.type,
          category: TransactionCategory.shopping,
          rememberCategory: true,
        );
        final corrected = (await repo.byId(row.id))!;
        expect(corrected.category, 'shopping');
        expect(corrected.categoryOrigin, 'user');
        expect(corrected.dedupeHash, row.dedupeHash);
        final future = await ingestSms(
          repo,
          body: sms
              .replaceAll('250', '300')
              .replaceAll('428500009999', '428500001111'),
          sender: 'VM-HDFCBK',
          receivedAt: at.add(const Duration(minutes: 1)),
        );
        expect(future!.category, TransactionCategory.shopping);
        final otherMerchant = await ingestSms(
          repo,
          body: sms
              .replaceAll('swiggy@icici', 'uber@icici')
              .replaceAll('428500009999', '428500002222'),
          sender: 'VM-HDFCBK',
          receivedAt: at.add(const Duration(minutes: 2)),
        );
        expect(otherMerchant!.category, TransactionCategory.transport);
        expect(
          (await repo.activeRules()),
          isEmpty,
        ); // no financial-direction rule learned
        await repo.editTxn(
          row.id,
          amountMinor: row.amountMinor,
          type: row.type,
          autoCategory: true,
          rememberCategory: true,
        );
        expect((await repo.byId(row.id))!.category, 'food');
        expect(await repo.activeCategoryRules(), isEmpty);
        // Resetting a future preference does not rewrite other saved transactions.
        expect(
          (await repo.byDedupeHash(future.dedupeHash))!.category,
          'shopping',
        );
      },
    );

    test(
      'manual categories and automatic recategorisation survive editing',
      () async {
        await repo.addManual(
          amountMinor: 1000,
          note: 'Cafe lunch',
          category: TransactionCategory.other,
        );
        var row = (await repo.getRange(DateTime(2020), DateTime(2030))).single;
        expect(row.categoryOrigin, 'user');
        await repo.editTxn(
          row.id,
          amountMinor: 2000,
          type: 'credit',
          note: 'Uber',
        );
        row = (await repo.byId(row.id))!;
        expect(row.category, 'other');
        expect(row.categoryOrigin, 'user');
        await repo.editTxn(
          row.id,
          amountMinor: 2000,
          type: 'credit',
          note: 'Uber',
          autoCategory: true,
        );
        row = (await repo.byId(row.id))!;
        expect(row.category, 'transport');
        expect(row.type, 'credit');
        expect(row.amountMinor, 2000);
      },
    );

    test(
      'review state and deduplication remain independent from merchant category',
      () async {
        await repo.saveCategoryRule(
          'your Netflix subscription',
          TransactionCategory.entertainment,
        );
        final result = await ingestSms(
          repo,
          body: 'Rs 499 towards your Netflix subscription',
          sender: 'VM-NFLX',
          receivedAt: at,
        );
        final row = (await repo.reviewQueue()).single;
        expect(row.category, 'entertainment');
        expect(result!.category, TransactionCategory.entertainment);
        expect(await repo.getRange(DateTime(2020), DateTime(2030)), isEmpty);
        await repo.resolveReview(row.id, 'credit');
        expect((await repo.byId(row.id))!.category, 'entertainment');
        expect((await repo.byId(row.id))!.type, 'credit');
        await repo.softDelete(row.id);
        expect(
          await ingestSms(
            repo,
            body: 'Rs 499 towards your Netflix subscription',
            sender: 'VM-NFLX',
            receivedAt: at,
          ),
          isNull,
        );
      },
    );
  });

  test(
    'categories and merchant rules survive closing and reopening the database',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'ledgerly-categories-',
      );
      final file = File('${temp.path}/test.sqlite');
      addTearDown(() => temp.delete(recursive: true));
      var db = AppDatabase(NativeDatabase(file));
      var repo = TransactionRepository(db, clock: () => at);
      await repo.saveCategoryRule(
        'SWIGGY@icici',
        TransactionCategory.groceries,
      );
      await ingestSms(repo, body: sms, sender: 'VM-HDFCBK', receivedAt: at);
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      repo = TransactionRepository(db);
      expect(
        (await repo.getRange(DateTime(2020), DateTime(2030))).single.category,
        'groceries',
      );
      expect((await repo.activeCategoryRules())['swiggy icici'], 'groceries');
    },
  );
}
