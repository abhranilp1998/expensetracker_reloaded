import 'package:expensetracker_reloaded/data/db/app_database.dart';
import 'package:expensetracker_reloaded/providers/providers.dart';
import 'package:expensetracker_reloaded/screens/comprehensive_settings_page.dart';
import 'package:expensetracker_reloaded/screens/history_page.dart';
import 'package:expensetracker_reloaded/screens/main_shell.dart';
import 'package:expensetracker_reloaded/services/app_settings.dart';
import 'package:expensetracker_reloaded/services/theme_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _disabledPreferences = {
  AppSettings.notificationsKey: false,
  AppSettings.hapticKey: false,
  AppSettings.animationsKey: false,
  AppSettings.eventLoggingKey: false,
};

Future<void> _openSettings(WidgetTester tester, {bool disabled = true}) async {
  SharedPreferences.setMockInitialValues(disabled ? _disabledPreferences : {});
  await AppSettings.load();
  await ThemeService.initialize();
  const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    channel,
    (_) async => 1,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    const ProviderScope(child: MaterialApp(home: ComprehensiveSettingsPage())),
  );
  await tester.pumpAndSettle();
}

Future<void> _backGesture(
  WidgetTester tester,
  String method, [
  double progress = 0,
]) async {
  final hasArgs =
      method == 'startBackGesture' || method == 'updateBackGestureProgress';
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall(
        method,
        hasArgs
            ? {
                'touchOffset': [5.0, 300.0],
                'progress': progress,
                'swipeEdge': 0,
              }
            : null,
      ),
    ),
    (_) {},
  );
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppSettings.animations = true;
    AppSettings.haptics = true;
    AppSettings.eventLogging = true;
  });
  tearDown(() {
    AppSettings.animations = true;
    AppSettings.haptics = true;
    AppSettings.eventLogging = true;
  });

  testWidgets('Settings loads saved disabled switches and can enable one', (
    tester,
  ) async {
    await _openSettings(tester);
    expect(tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value), [
      false,
      false,
      false,
      false,
    ]);
    final notifications = find.byType(Switch).at(1);
    await tester.ensureVisible(notifications);
    await tester.tap(notifications);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(notifications).value, isTrue);
    expect(await AppSettings.notificationsEnabled(), isTrue);
  });

  for (final action in ['Clear All Preferences', 'Reset to Defaults']) {
    testWidgets('$action synchronizes all feature switches', (tester) async {
      await _openSettings(tester, disabled: false);
      final animations = find.byType(Switch).first;
      await tester.ensureVisible(animations);
      await tester.tap(animations);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(animations).value, isFalse);
      expect(AppSettings.animations, isFalse);
      final button = action == 'Clear All Preferences'
          ? find.widgetWithText(ElevatedButton, action)
          : find.widgetWithText(OutlinedButton, action);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(action == 'Clear All Preferences' ? 'Clear' : 'Reset'),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value),
        [true, true, true, true],
      );
      expect(await AppSettings.notificationsEnabled(), isTrue);
      expect(AppSettings.animations, isTrue);
      expect(AppSettings.haptics, isTrue);
      expect(AppSettings.eventLogging, isTrue);
    });
  }

  for (final filter in ['Day', 'Week', 'Month']) {
    testWidgets('Activity $filter filter refreshes at the calendar boundary', (
      tester,
    ) async {
      // Sunday -> Monday also crosses the month boundary.
      var now = DateTime(2026, 5, 31, 23, 59);
      final row = TxnRow(
        id: 'prior-period',
        amountMinor: 100,
        type: 'debit',
        source: 'manual',
        occurredAt: now.millisecondsSinceEpoch,
        dedupeHash: 'prior-period',
        createdAt: 0,
        updatedAt: 0,
        deleted: false,
        syncStatus: 'pending',
        schemaVersion: 1,
        category: 'other',
        categoryOrigin: 'fallback',
        status: 'confirmed',
        note: 'prior-period purchase',
      );
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(() => now),
          allTransactionsProvider.overrideWith((ref) => Stream.value([row])),
        ],
      );
      try {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: HistoryPage()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(filter));
        await tester.pumpAndSettle();
        expect(find.text('prior-period purchase'), findsOneWidget);
        now = DateTime(2026, 6, 1, 0, 1);
        // Let the real currentDayProvider timer fire, without a DB update or tap.
        await tester.pump(const Duration(minutes: 2));
        await tester.pumpAndSettle();
        expect(find.text('prior-period purchase'), findsNothing);
        expect(find.text('No transactions'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      }
    });
  }

  for (final tab in [MainShell.homeIndex, 3]) {
    for (final useGesture in [true, false]) {
      testWidgets(
        '${useGesture ? 'Predictive' : 'Button'} Back closes tab $tab drawer first',
        (tester) async {
          final scaffold = GlobalKey<ScaffoldState>();
          final container = ProviderContainer(
            overrides: [
              reviewQueueProvider.overrideWith((ref) => Stream.value(const [])),
            ],
          );
          addTearDown(container.dispose);
          container.read(shellTabProvider.notifier).select(tab);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                home: MainShell(
                  pagesOverride: [
                    for (var i = 0; i < 4; i++)
                      i == tab
                          ? Scaffold(
                              key: scaffold,
                              drawer: const Drawer(child: Text('open drawer')),
                              body: Text('tab $i'),
                            )
                          : Text('tab $i'),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          scaffold.currentState!.openDrawer();
          await tester.pumpAndSettle();
          expect(scaffold.currentState!.isDrawerOpen, isTrue);
          if (useGesture) {
            await _backGesture(tester, 'startBackGesture');
            await _backGesture(tester, 'updateBackGestureProgress', 0.4);
            await _backGesture(tester, 'cancelBackGesture');
            await tester.pumpAndSettle();
            expect(scaffold.currentState!.isDrawerOpen, isTrue);
            expect(container.read(shellTabProvider), tab);
            expect(find.text('Leaving already?'), findsNothing);
            await _backGesture(tester, 'startBackGesture');
            await _backGesture(tester, 'updateBackGestureProgress', 0.9);
            await _backGesture(tester, 'commitBackGesture');
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();
          expect(scaffold.currentState!.isDrawerOpen, isFalse);
          expect(container.read(shellTabProvider), tab);
          expect(find.text('Leaving already?'), findsNothing);
          // Once the drawer is closed, the shell's usual Back behavior resumes.
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          if (tab == MainShell.homeIndex) {
            expect(find.text('Leaving already?'), findsOneWidget);
          } else {
            expect(container.read(shellTabProvider), MainShell.homeIndex);
            expect(find.text('Leaving already?'), findsNothing);
          }
        },
      );
    }
  }
}
