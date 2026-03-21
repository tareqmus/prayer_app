import 'dart:convert';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Caches a full month of prayer times in SharedPreferences so notifications
/// can be scheduled weeks ahead, firing even when the app is closed.
class PrayerCacheService {
  static const _kLat = 'prayer_cache_lat';
  static const _kLng = 'prayer_cache_lng';
  static const _kMonth = 'prayer_cache_month';
  static const _kFetchedAt = 'prayer_cache_fetched_at';
  static const _kDayPrefix = 'prayer_times_';
  static const _kWindowDays = 7;
  static const _kLocationThreshold = 0.005; // ~0.5 km in degrees

  static const _prayerKeys = {
    'Fajr',
    'Sunrise',
    'Dhuhr',
    'Asr',
    'Maghrib',
    'Isha',
  };

  static final _dateFormat = DateFormat('yyyy-MM-dd');
  static final _monthFormat = DateFormat('yyyy-MM');

  // ---------------------------------------------------------------------------
  // Write
  // ---------------------------------------------------------------------------

  /// Persist a full calendar API response (one or more months) to prefs.
  /// [dayEntries] is the raw `data[]` array from the Aladhan calendar endpoint.
  static Future<void> saveCalendarData(
    double lat,
    double lng,
    List<Map<String, dynamic>> dayEntries,
  ) async {
    final prefs = await SharedPreferences.getInstance();

    for (final entry in dayEntries) {
      final rawDate =
          entry['date']?['gregorian']?['date'] as String?; // "21-03-2026"
      final timings = entry['timings'] as Map<String, dynamic>?;
      if (rawDate == null || timings == null) continue;

      // Convert dd-MM-yyyy → yyyy-MM-dd
      final parts = rawDate.split('-');
      if (parts.length != 3) continue;
      final dateKey = '${parts[2]}-${parts[1]}-${parts[0]}';

      // Extract only the 6 prayers we care about, strip timezone suffixes
      final filtered = <String, String>{};
      for (final key in _prayerKeys) {
        final raw = timings[key] as String?;
        if (raw != null) filtered[key] = raw.split(' ').first;
      }

      await prefs.setString('$_kDayPrefix$dateKey', jsonEncode(filtered));
    }

    final todayMonth = _monthFormat.format(DateTime.now());
    await prefs.setString(_kLat, lat.toString());
    await prefs.setString(_kLng, lng.toString());
    await prefs.setString(_kMonth, todayMonth);
    await prefs.setString(_kFetchedAt, DateTime.now().toIso8601String());
  }

  // ---------------------------------------------------------------------------
  // Read
  // ---------------------------------------------------------------------------

  /// Returns cached timings for [date], or `null` if not cached.
  static Future<Map<String, String>?> getTimingsForDate(DateTime date) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_kDayPrefix${_dateFormat.format(date)}';
    final raw = prefs.getString(key);
    if (raw == null) return null;
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  /// Returns all cached dates in ascending order.
  static Future<List<DateTime>> getCachedDates() async {
    final prefs = await SharedPreferences.getInstance();
    final dates = <DateTime>[];
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(_kDayPrefix)) continue;
      final datePart = key.substring(_kDayPrefix.length); // "yyyy-MM-dd"
      try {
        dates.add(_dateFormat.parse(datePart));
      } catch (_) {}
    }
    dates.sort();
    return dates;
  }

  // ---------------------------------------------------------------------------
  // Validity
  // ---------------------------------------------------------------------------

  /// Returns `true` if the cache is fresh enough to skip a network fetch.
  static Future<bool> isCacheValid(double lat, double lng) async {
    final prefs = await SharedPreferences.getInstance();

    // 1. No fetch has ever succeeded
    final fetchedAt = prefs.getString(_kFetchedAt);
    if (fetchedAt == null) return false;

    // 2. Month rolled over (cache doesn't cover today)
    final cachedMonth = prefs.getString(_kMonth) ?? '';
    final todayMonth = _monthFormat.format(DateTime.now());
    if (cachedMonth != todayMonth) return false;

    // 3. Location changed by more than ~0.5 km
    final storedLat = double.tryParse(prefs.getString(_kLat) ?? '');
    final storedLng = double.tryParse(prefs.getString(_kLng) ?? '');
    if (storedLat == null || storedLng == null) return false;
    if ((lat - storedLat).abs() > _kLocationThreshold ||
        (lng - storedLng).abs() > _kLocationThreshold) {
      return false;
    }

    // 4. Fewer than _kWindowDays future days remain in cache
    final dates = await getCachedDates();
    final today = DateTime.now();
    final futureDates = dates.where((d) =>
        !d.isBefore(DateTime(today.year, today.month, today.day)));
    if (futureDates.length < _kWindowDays) return false;

    return true;
  }

  // ---------------------------------------------------------------------------
  // Invalidation
  // ---------------------------------------------------------------------------

  /// Wipes all prayer time cache entries and metadata.
  static Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    final keysToRemove = prefs
        .getKeys()
        .where((k) => k.startsWith(_kDayPrefix))
        .toList();
    for (final k in keysToRemove) {
      await prefs.remove(k);
    }
    await prefs.remove(_kLat);
    await prefs.remove(_kLng);
    await prefs.remove(_kMonth);
    await prefs.remove(_kFetchedAt);
  }
}
