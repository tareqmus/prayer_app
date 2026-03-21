import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:geocoding/geocoding.dart';
import 'notification_service.dart';
import 'notification_preferences.dart';

class PrayerTimesScreen extends StatefulWidget {
  const PrayerTimesScreen({super.key});

  @override
  _PrayerTimesScreenState createState() => _PrayerTimesScreenState();
}

class _PrayerTimesScreenState extends State<PrayerTimesScreen> {
  static const _prayerOrder = ['Fajr', 'Sunrise', 'Dhuhr', 'Asr', 'Maghrib', 'Isha'];

  Map<String, String>? prayerTimes;
  Map<String, String>? rawPrayerTimes;
  Map<String, bool> _notifEnabled = {};
  String? location;
  bool isLoading = true;
  String errorMessage = '';
  String _loadingMessage = 'Getting your location...';

  String? _nextPrayerName;
  Duration _timeUntilNext = Duration.zero;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
    _fetchPrayerTimes();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    final prefs = await NotificationPreferences.loadAll();
    if (mounted) setState(() => _notifEnabled = prefs);
  }

  String _friendlyError(String raw) {
    final msg = raw.toLowerCase();
    if (msg.contains('permanently denied')) {
      return 'Location permission is blocked. Enable it in Settings → Apps → Prayer → Permissions.';
    } else if (msg.contains('permission') || msg.contains('denied')) {
      return 'Location permission is required. Please allow it and try again.';
    } else if (msg.contains('location services') || msg.contains('disabled')) {
      return 'Location is turned off. Please enable it in Settings.';
    } else if (msg.contains('failed to fetch') || msg.contains('status code') || msg.contains('socketexception')) {
      return 'Couldn\'t load prayer times. Check your internet connection.';
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _fetchPrayerTimes() async {
    if (mounted) {
      setState(() {
        isLoading = true;
        errorMessage = '';
        _loadingMessage = 'Getting your location...';
      });
    }

    try {
      Position position = await _determinePosition();

      if (mounted) setState(() => _loadingMessage = 'Calculating prayer times...');

      final placemarks = await placemarkFromCoordinates(
        position.latitude,
        position.longitude,
      );

      if (placemarks.isEmpty) throw Exception('Could not determine your location name.');

      final Placemark place = placemarks[0];
      location = "${place.locality}, ${place.administrativeArea}";

      final response = await http.get(
        Uri.parse(
          'https://api.aladhan.com/v1/timings?latitude=${position.latitude}&longitude=${position.longitude}&method=2',
        ),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data['data'] != null && data['data']['timings'] != null) {
          final timings = Map<String, String>.from(data['data']['timings']);

          final raw = _filterByKeys(timings);

          final formattedTimings = raw.map((key, value) {
            try {
              final cleanValue = value.split(' ').first;
              final time = DateFormat("HH:mm").parse(cleanValue);
              return MapEntry(key, DateFormat('hh:mm a').format(time));
            } catch (e) {
              return MapEntry(key, value);
            }
          });

          if (mounted) {
            setState(() {
              rawPrayerTimes = raw;
              prayerTimes = formattedTimings;
              isLoading = false;
            });
          }

          _startCountdown();

          for (final entry in raw.entries) {
            if (_notifEnabled[entry.key] == true) {
              await NotificationService().schedulePrayerNotification(
                prayerName: entry.key,
                rawTime24: entry.value,
              );
            }
          }
        } else {
          throw Exception('Unexpected response from prayer times service.');
        }
      } else {
        throw Exception('Failed to fetch prayer times. Status code: ${response.statusCode}');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          errorMessage = _friendlyError(e.toString());
          isLoading = false;
        });
      }
    }
  }

  Future<Position> _determinePosition() async {
    bool serviceEnabled;
    LocationPermission permission;

    serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw Exception('Location services are disabled.');
    }

    permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        throw Exception('Location permissions are denied.');
      }
    }

    if (permission == LocationPermission.deniedForever) {
      throw Exception('Location permissions are permanently denied.');
    }

    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
  }

  Map<String, String> _filterByKeys(Map<String, String> timings) {
    const keysToShow = {'Fajr', 'Sunrise', 'Dhuhr', 'Asr', 'Maghrib', 'Isha'};
    return Map.fromEntries(
      timings.entries.where((entry) => keysToShow.contains(entry.key)),
    );
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _updateNextPrayer();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        if (_timeUntilNext.inSeconds > 0) {
          _timeUntilNext -= const Duration(seconds: 1);
        } else {
          _updateNextPrayer();
        }
      });
    });
  }

  void _updateNextPrayer() {
    final raw = rawPrayerTimes;
    if (raw == null) return;
    final now = DateTime.now();

    for (final name in _prayerOrder) {
      final raw24 = raw[name];
      if (raw24 == null) continue;
      final clean = raw24.split(' ').first;
      final parts = clean.split(':');
      if (parts.length < 2) continue;
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null) continue;

      final prayerTime = DateTime(now.year, now.month, now.day, hour, minute);
      if (prayerTime.isAfter(now)) {
        _nextPrayerName = name;
        _timeUntilNext = prayerTime.difference(now);
        return;
      }
    }

    // All prayers passed — next is Fajr tomorrow
    final fajrRaw = raw['Fajr']?.split(' ').first ?? '00:00';
    final fajrParts = fajrRaw.split(':');
    final tomorrow = DateTime(
      now.year, now.month, now.day + 1,
      int.tryParse(fajrParts[0]) ?? 0,
      int.tryParse(fajrParts[1]) ?? 0,
    );
    _nextPrayerName = 'Fajr (tomorrow)';
    _timeUntilNext = tomorrow.difference(now);
  }

  Widget _buildCountdownBanner() {
    final h = _timeUntilNext.inHours;
    final m = _timeUntilNext.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = _timeUntilNext.inSeconds.remainder(60).toString().padLeft(2, '0');
    final timeStr = h > 0 ? '$h:$m:$s' : '$m:$s';

    return Card(
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Colors.white24),
      ),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Next Prayer',
                    style: TextStyle(color: Colors.grey, fontSize: 13)),
                const SizedBox(height: 4),
                Text(_nextPrayerName ?? '',
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.bold)),
              ],
            ),
            Text(
              timeStr,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 20),
          Text(
            _loadingMessage,
            style: const TextStyle(fontSize: 16, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView() {
    final isLocationError = errorMessage.toLowerCase().contains('location') ||
        errorMessage.toLowerCase().contains('permission');

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isLocationError ? Icons.location_off : Icons.wifi_off,
              size: 64,
              color: Colors.grey,
            ),
            const SizedBox(height: 20),
            Text(
              errorMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, height: 1.5),
            ),
            const SizedBox(height: 28),
            ElevatedButton.icon(
              onPressed: _fetchPrayerTimes,
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onToggleNotification(String prayerName, bool newValue) async {
    if (newValue) {
      await NotificationService().requestPermissions();
    }

    await NotificationPreferences.save(prayerName, newValue);
    if (mounted) setState(() => _notifEnabled[prayerName] = newValue);

    final raw24 = rawPrayerTimes?[prayerName];
    if (newValue && raw24 != null) {
      await NotificationService().schedulePrayerNotification(
        prayerName: prayerName,
        rawTime24: raw24,
      );
    } else {
      await NotificationService().cancelPrayerNotification(prayerName);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Prayer Times'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_outlined),
            tooltip: 'Test notification (10s)',
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                await NotificationService().requestPermissions();
                await NotificationService().scheduleTestNotification();
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Test notification fires in 10 seconds. Lock your screen!'),
                    duration: Duration(seconds: 4),
                  ),
                );
              } catch (e) {
                messenger.showSnackBar(
                  SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
                );
              }
            },
          ),
        ],
      ),
      body: isLoading
          ? _buildLoadingView()
          : errorMessage.isNotEmpty
              ? _buildErrorView()
              : prayerTimes == null
                  ? const Center(
                      child: Text('No prayer times available.',
                          style: TextStyle(fontSize: 16)))
                  : ListView(
                      padding: const EdgeInsets.all(16.0),
                      children: [
                        if (_nextPrayerName != null) _buildCountdownBanner(),
                        if (location != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16.0),
                            child: Text(
                              'Location: $location',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ..._filterByKeys(prayerTimes!).entries.map((entry) {
                          final isEnabled = _notifEnabled[entry.key] ?? false;
                          final isNext = entry.key == _nextPrayerName;
                          return Card(
                            elevation: 4,
                            shape: isNext
                                ? RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: const BorderSide(
                                        color: Colors.white, width: 1.5),
                                  )
                                : null,
                            margin: const EdgeInsets.symmetric(vertical: 8),
                            child: ListTile(
                              title: Text(entry.key,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold)),
                              subtitle: Text(entry.value,
                                  style: const TextStyle(fontSize: 16)),
                              trailing: IconButton(
                                icon: Icon(
                                  isEnabled
                                      ? Icons.notifications_active
                                      : Icons.notifications_off,
                                  color:
                                      isEnabled ? Colors.white : Colors.grey,
                                ),
                                tooltip: isEnabled
                                    ? 'Disable notification'
                                    : 'Enable notification',
                                onPressed: () =>
                                    _onToggleNotification(entry.key, !isEnabled),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
    );
  }
}
