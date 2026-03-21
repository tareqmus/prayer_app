import 'package:shared_preferences/shared_preferences.dart';

class NotificationPreferences {
  static const List<String> prayers = [
    'Fajr',
    'Sunrise',
    'Dhuhr',
    'Asr',
    'Maghrib',
    'Isha',
  ];

  static String _key(String prayerName) => 'notif_enabled_$prayerName';

  static Future<Map<String, bool>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      for (final p in prayers) p: prefs.getBool(_key(p)) ?? false,
    };
  }

  static Future<void> save(String prayerName, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(prayerName), enabled);
  }
}
