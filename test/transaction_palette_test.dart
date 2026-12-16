import 'dart:math' as math;

import 'package:expensetracker_reloaded/domain/categories/transaction_category.dart';
import 'package:expensetracker_reloaded/theme/transaction_palette.dart';
import 'package:expensetracker_reloaded/widgets/add_transaction_sheet.dart';
import 'package:expensetracker_reloaded/widgets/transaction_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'category and amount text have readable contrast in light and dark cards',
    () {
      for (final brightness in Brightness.values) {
        for (final category in TransactionCategory.values) {
          final accent = TransactionPalette.accent(category, brightness);
          final surface = brightness == Brightness.dark
              ? const Color(0xFF121212)
              : Colors.white;
          final background = Color.alphaBlend(
            accent.withValues(
              alpha: brightness == Brightness.dark ? 0.15 : 0.08,
            ),
            surface,
          );
          for (final foreground in [
            accent,
            TransactionPalette.direction('debit', brightness),
            TransactionPalette.direction('credit', brightness),
          ]) {
            final a = foreground.computeLuminance(),
                b = background.computeLuminance();
            expect(
              (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05),
              greaterThanOrEqualTo(4.5),
              reason: '${category.name} / $brightness / $foreground',
            );
          }
        }
      }
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'same category is stable across list positions in $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.5),
                  ),
                  child: Column(
                    children: [
                      for (final index in [0, 12])
                        TransactionTile(
                          index: index,
                          transaction: {
                            'amountMinor': 25000,
                            'type': 'debit',
                            'category': 'food',
                            'message': 'A very long restaurant merchant name',
                            'time': '2026-12-14T10:00:00',
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Food & dining · Expense ↓'), findsNWidgets(2));
        expect(find.byIcon(Icons.restaurant_outlined), findsNWidgets(2));
        final labels = tester.widgetList<Text>(
          find.text('Food & dining · Expense ↓'),
        );
        expect(labels.map((label) => label.style!.color).toSet(), {
          TransactionPalette.accent(TransactionCategory.food, brightness),
        });
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'category selection and future merchant preference are returned by edit sheet',
    (tester) async {
      ManualEntry? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showAddTransactionSheet(
                context,
                initial: const ManualEntry(amountMinor: 25000, type: 'debit'),
                merchant: 'Swiggy',
              ),
              child: const Text('edit'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('categoryField')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groceries').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('rememberCategory')));
      await tester.tap(find.byKey(const Key('rememberCategory')));
      await tester.ensureVisible(find.byKey(const Key('saveTxn')));
      await tester.tap(find.byKey(const Key('saveTxn')));
      await tester.pumpAndSettle();
      expect(result!.category, TransactionCategory.groceries);
      expect(result!.rememberCategory, isTrue);
      expect(result!.amountMinor, 25000);
    },
  );
}
