import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:intl/intl.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const MethodChannel _batteryChannel =
      MethodChannel('prayer_app/battery');

  // Legacy flat IDs (0–5) — kept for cancellation of pre-migration alarms.
  static const Map<String, int> _prayerIds = {
    'Fajr': 0,
    'Sunrise': 1,
    'Dhuhr': 2,
    'Asr': 3,
    'Maghrib': 4,
    'Isha': 5,
  };

  // Epoch for computing unique per-day notification IDs.
  // Formula: dayOffset * 10 + prayerIndex  (test notification uses ID 99)
  static final _idEpoch = DateTime(2026, 1, 1);

  static int _notificationIdForDate(String prayerName, DateTime date) {
    final dayOffset = date
        .difference(_idEpoch)
        .inDays;
    return dayOffset * 10 + (_prayerIds[prayerName] ?? 0);
  }

  // ---------------------------------------------------------------------------
  // Notification details
  // ---------------------------------------------------------------------------

  AndroidNotificationDetails get _androidDetails => AndroidNotificationDetails(
        'prayer_channel_v3',
        'Prayer Times',
        channelDescription: 'Reminders for each prayer time',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        sound: const RawResourceAndroidNotificationSound('duaa'),
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 500, 200, 500]),
        actions: const [
          AndroidNotificationAction(
            'dismiss',
            'Dismiss',
            cancelNotification: true,
          ),
        ],
      );

  static const DarwinNotificationDetails _darwinDetails =
      DarwinNotificationDetails(
    presentAlert: true,
    presentSound: true,
    sound: 'duaa.mp3',
    categoryIdentifier: 'prayer_category',
  );

  NotificationDetails get _notifDetails =>
      NotificationDetails(android: _androidDetails, iOS: _darwinDetails);

  // ---------------------------------------------------------------------------
  // Initialisation
  // ---------------------------------------------------------------------------

  Future<void> initialize() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _plugin.initialize(initSettings);
  }

  Future<bool> requestPermissions() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();

    bool granted = false;
    if (android != null) {
      granted = await android.requestNotificationsPermission() ?? false;
    }
    if (ios != null) {
      granted = await ios.requestPermissions(
            alert: true,
            badge: false,
            sound: true,
          ) ??
          false;
    }
    return granted;
  }

  /// Android only. Opens the system dialog to exempt this app from battery
  /// optimization (Doze mode), which is required for exact alarms to fire
  /// reliably when the app is closed. Safe to call on iOS — the channel is
  /// simply not present and the PlatformException is swallowed.
  Future<void> requestBatteryOptimizationExemption() async {
    try {
      final bool isIgnoring =
          await _batteryChannel.invokeMethod('isIgnoringBatteryOptimizations');
      if (!isIgnoring) {
        await _batteryChannel.invokeMethod('requestIgnoreBatteryOptimizations');
      }
    } on PlatformException {
      // Not on Android or channel unavailable — ignore silently.
    }
  }

  // ---------------------------------------------------------------------------
  // Schedule — single day (legacy / same-day toggle path)
  // ---------------------------------------------------------------------------

  /// Schedules a notification for [prayerName] on **today** only.
  /// Kept for backward compatibility with the toggle-on path.
  Future<void> schedulePrayerNotification({
    required String prayerName,
    required String rawTime24,
  }) async {
    final id = _prayerIds[prayerName];
    if (id == null) return;

    await _plugin.cancel(id);

    final cleanTime = rawTime24.split(' ').first;
    final parts = cleanTime.split(':');
    if (parts.length < 2) return;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return;

    final location = tz.local;
    final now = tz.TZDateTime.now(location);
    final scheduledDate = tz.TZDateTime(
      location,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );

    if (scheduledDate.isBefore(now)) return;

    await _scheduleWithFallback(
      id: id,
      title: '$prayerName Prayer',
      body:
          'It\'s time for $prayerName. Prayer time is ${_formatTime(hour, minute)}.',
      scheduledDate: scheduledDate,
      details: _notifDetails,
    );
  }

  // ---------------------------------------------------------------------------
  // Schedule — specific date (multi-day path)
  // ---------------------------------------------------------------------------

  /// Schedules a notification for [prayerName] on the given [date].
  /// Uses an epoch-based ID so each day × prayer combination is unique.
  Future<void> schedulePrayerNotificationForDate({
    required String prayerName,
    required String rawTime24,
    required DateTime date,
  }) async {
    final cleanTime = rawTime24.split(' ').first;
    final parts = cleanTime.split(':');
    if (parts.length < 2) return;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return;

    final location = tz.local;
    final scheduledDate = tz.TZDateTime(
      location,
      date.year,
      date.month,
      date.day,
      hour,
      minute,
    );

    if (scheduledDate.isBefore(tz.TZDateTime.now(location))) return;

    final id = _notificationIdForDate(prayerName, date);

    await _scheduleWithFallback(
      id: id,
      title: '$prayerName Prayer',
      body:
          'It\'s time for $prayerName. Prayer time is ${_formatTime(hour, minute)}.',
      scheduledDate: scheduledDate,
      details: _notifDetails,
    );
  }

  // ---------------------------------------------------------------------------
  // Cancel
  // ---------------------------------------------------------------------------

  /// Cancels today's notification for [prayerName] (legacy flat ID).
  Future<void> cancelPrayerNotification(String prayerName) async {
    final id = _prayerIds[prayerName];
    if (id != null) await _plugin.cancel(id);
  }

  /// Cancels all future prayer notifications across a 35-day window,
  /// including legacy flat IDs 0–5 from before the multi-day migration.
  Future<void> cancelAllFuturePrayerNotifications() async {
    // Cancel legacy flat IDs
    for (final id in _prayerIds.values) {
      await _plugin.cancel(id);
    }

    // Cancel epoch-based IDs for the next 35 days
    final today = DateTime.now();
    for (var i = 0; i <= 35; i++) {
      final day = today.add(Duration(days: i));
      for (final name in _prayerIds.keys) {
        await _plugin.cancel(_notificationIdForDate(name, day));
      }
    }
  }

  /// Cancels all future notifications for a single [prayerName] across
  /// a 35-day window.
  Future<void> cancelAllFuturePrayerNotificationsForPrayer(
      String prayerName) async {
    // Cancel legacy flat ID
    final flatId = _prayerIds[prayerName];
    if (flatId != null) await _plugin.cancel(flatId);

    // Cancel epoch-based IDs
    final today = DateTime.now();
    for (var i = 0; i <= 35; i++) {
      final day = today.add(Duration(days: i));
      await _plugin.cancel(_notificationIdForDate(prayerName, day));
    }
  }

  // ---------------------------------------------------------------------------
  // Test notification
  // ---------------------------------------------------------------------------

  Future<void> scheduleTestNotification({int secondsFromNow = 10}) async {
    const id = 99;
    await _plugin.cancel(id);

    final scheduled =
        tz.TZDateTime.now(tz.local).add(Duration(seconds: secondsFromNow));

    await _scheduleWithFallback(
      id: id,
      title: 'Test Notification',
      body: 'Your prayer notifications are working correctly!',
      scheduledDate: scheduled,
      details: _notifDetails,
    );
  }

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  Future<void> _scheduleWithFallback({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails details,
  }) async {
    try {
      await _plugin.zonedSchedule(
        id, title, body, scheduledDate, details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    } on PlatformException {
      // Exact alarms not permitted — prompt user to grant via settings
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestExactAlarmsPermission();

      // Still register inexact so the alarm isn't lost entirely
      await _plugin.zonedSchedule(
        id, title, body, scheduledDate, details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  }

  String _formatTime(int hour, int minute) {
    final dt = DateTime(0, 1, 1, hour, minute);
    return DateFormat('hh:mm a').format(dt);
  }
}
