import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:intl/intl.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const Map<String, int> _prayerIds = {
    'Fajr': 0,
    'Sunrise': 1,
    'Dhuhr': 2,
    'Asr': 3,
    'Maghrib': 4,
    'Isha': 5,
  };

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

  Future<void> schedulePrayerNotification({
    required String prayerName,
    required String rawTime24,
  }) async {
    final id = _prayerIds[prayerName];
    if (id == null) return;

    await _plugin.cancel(id);

    // Strip any timezone suffix like " (+03)"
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

    // Don't schedule if the time has already passed today
    if (scheduledDate.isBefore(now)) return;

    const androidDetails = AndroidNotificationDetails(
      'prayer_channel',
      'Prayer Times',
      channelDescription: 'Reminders for each prayer time',
      importance: Importance.high,
      priority: Priority.high,
    );

    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );

    const notifDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );

    await _scheduleWithFallback(
      id: id,
      title: '$prayerName Prayer',
      body: 'It\'s time for $prayerName. Prayer time is ${_formatTime(hour, minute)}.',
      scheduledDate: scheduledDate,
      details: notifDetails,
    );
  }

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
    } catch (e) {
      // Exact alarms not permitted — fall back to inexact (fires within a few minutes)
      await _plugin.zonedSchedule(
        id, title, body, scheduledDate, details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  }

  Future<void> scheduleTestNotification({int secondsFromNow = 10}) async {
    const id = 99;
    await _plugin.cancel(id);

    final scheduled = tz.TZDateTime.now(tz.local)
        .add(Duration(seconds: secondsFromNow));

    const androidDetails = AndroidNotificationDetails(
      'prayer_channel',
      'Prayer Times',
      channelDescription: 'Reminders for each prayer time',
      importance: Importance.high,
      priority: Priority.high,
    );

    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );

    await _scheduleWithFallback(
      id: id,
      title: 'Test Notification',
      body: 'Your prayer notifications are working correctly!',
      scheduledDate: scheduled,
      details: const NotificationDetails(android: androidDetails, iOS: darwinDetails),
    );
  }

  Future<void> cancelPrayerNotification(String prayerName) async {
    final id = _prayerIds[prayerName];
    if (id != null) await _plugin.cancel(id);
  }

  String _formatTime(int hour, int minute) {
    final dt = DateTime(0, 1, 1, hour, minute);
    return DateFormat('hh:mm a').format(dt);
  }
}
