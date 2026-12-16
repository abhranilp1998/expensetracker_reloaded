import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:expensetracker_reloaded/services/app_settings.dart';
import '../domain/categories/transaction_category.dart';
import '../theme/transaction_palette.dart';

/// Single notification entry point. Safe to call from the background SMS
/// isolate: it lazily initializes the plugin per isolate.
class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  /// Keep the original channel ID: a style update must not bypass a user's
  /// existing mute/sound settings by silently moving to a new channel.
  static NotificationDetails detailsFor({
    required String body,
    TransactionCategory category = TransactionCategory.other,
    bool needsReview = false,
  }) => NotificationDetails(
    android: AndroidNotificationDetails(
      'expense_tracker',
      'Expense Notifications',
      channelDescription: 'Notifications for detected transactions',
      importance: Importance.high,
      priority: Priority.high,
      icon: 'ic_stat_transaction',
      color: TransactionPalette.accent(
        category,
        Brightness.light,
        needsReview: needsReview,
      ),
      subText: needsReview ? 'Needs review' : category.label,
      styleInformation: BigTextStyleInformation(body),
      visibility: NotificationVisibility.private,
      onlyAlertOnce: true,
    ),
  );

  /// Dart's String.hashCode is not a persistent identifier across processes.
  /// Use the same digest in foreground and background isolates instead.
  static int stableId(String key) {
    final bytes = sha256.convert(utf8.encode(key)).bytes;
    final id =
        ((bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3]) &
        0x7fffffff;
    return id == 0 ? 1 : id;
  }

  /// Payload on "Needs review" notifications; tapping one opens Review.
  static const reviewPayload = 'review';

  /// Payload of the last tapped notification, until the UI consumes it
  /// (MainShell listens and switches to the Review tab).
  static final ValueNotifier<String?> pendingPayload = ValueNotifier(null);

  static Future<void> initialize() async {
    if (_initialized) return;
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_transaction'),
      ),
      onDidReceiveNotificationResponse: handleResponse,
    );
    _initialized = true;
  }

  /// Tap on a notification while the app is running or in the background.
  static void handleResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload != null && payload.isNotEmpty) pendingPayload.value = payload;
  }

  /// Cold start: the app was launched by tapping a notification.
  static Future<void> checkLaunchDetails() async {
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      final response = details?.notificationResponse;
      if ((details?.didNotificationLaunchApp ?? false) && response != null) {
        handleResponse(response);
      }
    } catch (e) {
      debugPrint('notification launch details unavailable: $e');
    }
  }

  /// [key] makes the id stable per transaction so notifications stack
  /// instead of overwriting each other.
  /// Does nothing when Settings > Notifications is off (bug #11).
  static Future<void> show(
    String title,
    String body, {
    String? key,
    String? payload,
    TransactionCategory category = TransactionCategory.other,
    bool needsReview = false,
  }) async {
    if (!await AppSettings.notificationsEnabled()) return;
    await initialize();
    final id = stableId(
      key ?? '$title$body${DateTime.now().microsecondsSinceEpoch}',
    );
    await _plugin.show(
      id,
      title,
      body,
      detailsFor(body: body, category: category, needsReview: needsReview),
      payload: payload,
    );
  }
}
