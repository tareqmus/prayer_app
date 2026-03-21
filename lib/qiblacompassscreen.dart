import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';

class QiblaCompassScreen extends StatefulWidget {
  const QiblaCompassScreen({super.key});

  @override
  _QiblaCompassScreenState createState() => _QiblaCompassScreenState();
}

class _QiblaCompassScreenState extends State<QiblaCompassScreen> {
  double? qiblaDirection;
  String errorMessage = '';
  Position? currentPosition;

  @override
  void initState() {
    super.initState();
    _calculateQiblaDirection();
  }

  String _friendlyError(String raw) {
    final msg = raw.toLowerCase();
    if (msg.contains('permanently denied')) {
      return 'Location permission is blocked. Enable it in Settings → Apps → Prayer → Permissions.';
    } else if (msg.contains('permission') || msg.contains('denied')) {
      return 'Location permission is required. Please allow it and try again.';
    } else if (msg.contains('location services') || msg.contains('disabled')) {
      return 'Location is turned off. Please enable it in Settings.';
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _calculateQiblaDirection() async {
    if (mounted) {
      setState(() {
        errorMessage = '';
        qiblaDirection = null;
      });
    }

    try {
      Position position = await _determinePosition();
      currentPosition = position;

      const kaabaLatitude = 21.4225;
      const kaabaLongitude = 39.8262;

      final userLatitude = position.latitude * pi / 180.0;
      final deltaLongitude = (kaabaLongitude - position.longitude) * pi / 180.0;

      final y = sin(deltaLongitude) * cos(kaabaLatitude * pi / 180.0);
      final x = cos(userLatitude) * sin(kaabaLatitude * pi / 180.0) -
          sin(userLatitude) *
              cos(kaabaLatitude * pi / 180.0) *
              cos(deltaLongitude);

      final bearing = atan2(y, x) * 180 / pi;

      if (mounted) {
        setState(() {
          qiblaDirection = (bearing + 360) % 360;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          errorMessage = _friendlyError(e.toString());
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

  String _getCardinalDirection(double angle) {
    if (angle >= 337.5 || angle < 22.5) return 'N';
    if (angle >= 22.5 && angle < 67.5) return 'NE';
    if (angle >= 67.5 && angle < 112.5) return 'E';
    if (angle >= 112.5 && angle < 157.5) return 'SE';
    if (angle >= 157.5 && angle < 202.5) return 'S';
    if (angle >= 202.5 && angle < 247.5) return 'SW';
    if (angle >= 247.5 && angle < 292.5) return 'W';
    return 'NW';
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_off, size: 64, color: Colors.grey),
            const SizedBox(height: 20),
            Text(
              errorMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, height: 1.5),
            ),
            const SizedBox(height: 28),
            ElevatedButton.icon(
              onPressed: _calculateQiblaDirection,
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Qibla Compass'),
        centerTitle: true,
      ),
      body: errorMessage.isNotEmpty
          ? _buildErrorView()
          : qiblaDirection == null
              ? const Center(child: CircularProgressIndicator())
              : _buildCompassView(),
    );
  }

  Widget _buildCompassView() {
    final qiblaAngle = qiblaDirection!;

    return StreamBuilder<CompassEvent>(
      stream: FlutterCompass.events,
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data?.heading == null) {
          return const Center(
            child: Text(
              'Compass not available on this device.',
              style: TextStyle(color: Colors.grey, fontSize: 16),
              textAlign: TextAlign.center,
            ),
          );
        }

        final heading = snapshot.data!.heading!;

        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Rotating arrows — only this part is inside StreamBuilder
            Stack(
              alignment: Alignment.center,
              children: [
                Transform.rotate(
                  angle: -qiblaAngle * pi / 180,
                  child: const Icon(Icons.navigation, size: 150, color: Colors.red),
                ),
                Transform.rotate(
                  angle: -heading * pi / 180,
                  child: const Icon(Icons.navigation, size: 150, color: Colors.blue),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Arrow legend
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.navigation, size: 14, color: Colors.red),
                SizedBox(width: 4),
                Text('Qibla', style: TextStyle(fontSize: 13, color: Colors.grey)),
                SizedBox(width: 24),
                Icon(Icons.navigation, size: 14, color: Colors.blue),
                SizedBox(width: 4),
                Text('You', style: TextStyle(fontSize: 13, color: Colors.grey)),
              ],
            ),
            const SizedBox(height: 6),

            // Instruction
            const Text(
              'Rotate your phone until the red arrow points up',
              style: TextStyle(fontSize: 13, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),

            // Qibla bearing
            Text(
              '${qiblaAngle.toStringAsFixed(1)}° ${_getCardinalDirection(qiblaAngle)}',
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Qibla Direction from North',
              style: TextStyle(fontSize: 15, color: Colors.grey),
            ),
            const SizedBox(height: 20),

            // Coordinates
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Text(
                  'Lat: ${currentPosition?.latitude.toStringAsFixed(4) ?? "N/A"}',
                  style: const TextStyle(fontSize: 15),
                ),
                Text(
                  'Lon: ${currentPosition?.longitude.toStringAsFixed(4) ?? "N/A"}',
                  style: const TextStyle(fontSize: 15),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
