import 'package:expensetracker_reloaded/domain/categories/transaction_category.dart';
import 'package:expensetracker_reloaded/services/notification_service.dart';
import 'package:expensetracker_reloaded/services/app_settings.dart';
import 'package:expensetracker_reloaded/theme/transaction_palette.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'notification identity is a pinned positive digest, not runtime hashCode',
    () {
      expect(NotificationService.stableId('abc'), 0x3a7816bf);
      expect(
        NotificationService.stableId('abc'),
        NotificationService.stableId('abc'),
      );
      expect(
        NotificationService.stableId('other'),
        isNot(NotificationService.stableId('abc')),
      );
    },
  );

  test(
    'category notification uses shared accent, expanded content and private visibility',
    () {
      final details = NotificationService.detailsFor(
        body: '₹250 spent · Swiggy',
        category: TransactionCategory.food,
      ).android!;
      expect(
        details.channelId,
        'expense_tracker',
      ); // retain user channel preferences
      expect(
        details.color,
        TransactionPalette.accent(TransactionCategory.food, Brightness.light),
      );
      expect(details.subText, 'Food & dining');
      expect(details.icon, 'ic_stat_transaction');
      expect(
        (details.styleInformation as BigTextStyleInformation).bigText,
        '₹250 spent · Swiggy',
      );
      expect(details.visibility, NotificationVisibility.private);
      expect(details.onlyAlertOnce, isTrue);
      final review = NotificationService.detailsFor(
        body: 'Tap to review',
        category: TransactionCategory.food,
        needsReview: true,
      ).android!;
      expect(review.subText, 'Needs review');
      expect(
        review.color,
        TransactionPalette.accent(
          TransactionCategory.food,
          Brightness.light,
          needsReview: true,
        ),
      );
    },
  );

  test(
    'posting honours notification toggle and sends category details through plugin',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      SharedPreferences.setMockInitialValues({
        AppSettings.notificationsKey: false,
      });
      await NotificationService.show(
        'Food',
        '₹250 spent',
        key: 'abc',
        category: TransactionCategory.food,
      );
      expect(calls, isEmpty);
      await AppSettings.set(AppSettings.notificationsKey, true);
      await NotificationService.show(
        'Needs review',
        '₹250 · tap to review',
        key: 'abc',
        category: TransactionCategory.food,
        needsReview: true,
        payload: NotificationService.reviewPayload,
      );
      final show = calls.singleWhere((call) => call.method == 'show');
      final args = show.arguments as Map;
      expect(args['id'], 0x3a7816bf);
      expect(args['payload'], 'review');
      final android = args['platformSpecifics'] as Map;
      expect(android['icon'], 'ic_stat_transaction');
      expect(android['subText'], 'Needs review');
      expect(android['channelId'], 'expense_tracker');
    },
  );
}
