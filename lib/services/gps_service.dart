import 'dart:async';

import 'package:geolocator/geolocator.dart';

// GPS-specific application exception.
class GpsException implements Exception {
  const GpsException(this.message);

  final String message;

  @override
  String toString() => message;
}

class GpsService {
  GpsService._();

  static const Duration locationTimeout =
  Duration(seconds: 20);

  // Retrieve a validated device location.
  static Future<Position> getCurrentLocation() async {
    try {
      // Step 1: Check whether location services
      // are enabled on the device.
      final serviceEnabled =
      await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        throw const GpsException(
          'Location services are turned off. '
              'Please enable Location in device settings.',
        );
      }

      // Step 2: Check location permission.
      var permission =
      await Geolocator.checkPermission();

      // Request permission when necessary.
      if (permission == LocationPermission.denied) {
        permission =
        await Geolocator.requestPermission();
      }

      // Permission permanently denied.
      if (permission ==
          LocationPermission.deniedForever) {
        throw const GpsException(
          'Location permission is permanently denied. '
              'Please allow location access in App Settings.',
        );
      }

      // Permission not granted.
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        throw const GpsException(
          'Location permission was not granted. '
              'Please allow location access and try again.',
        );
      }

      // Step 3: Retrieve GPS coordinates.
      final position =
      await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).timeout(locationTimeout);

      // Step 4: Validate GPS coordinates.
      final latitude = position.latitude;
      final longitude = position.longitude;

      if (!latitude.isFinite ||
          !longitude.isFinite ||
          latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180) {
        throw const GpsException(
          'Invalid GPS coordinates received. '
              'Please try again.',
        );
      }

      return position;
    } on GpsException {
      rethrow;
    } on TimeoutException {
      throw const GpsException(
        'GPS location request timed out. '
            'Please move to an open area and try again.',
      );
    } catch (_) {
      throw const GpsException(
        'Unable to obtain your current location. '
            'Please check location services and permissions.',
      );
    }
  }
}