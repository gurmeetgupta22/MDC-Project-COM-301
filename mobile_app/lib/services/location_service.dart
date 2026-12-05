import 'dart:async';
import 'dart:math';
import 'package:geolocator/geolocator.dart';

class GpsTelemetry {
  final double latitude;
  final double longitude;
  final double speedKmh;
  final double heading;
  final double altitude;
  final DateTime timestamp;
  final String locationName;
  final bool isRealGps;

  GpsTelemetry({
    required this.latitude,
    required this.longitude,
    required this.speedKmh,
    required this.heading,
    required this.altitude,
    required this.timestamp,
    required this.locationName,
    this.isRealGps = false,
  });

  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'speed_kmh': speedKmh,
    'heading': heading,
    'altitude': altitude,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'location_name': locationName,
    'is_real_gps': isRealGps,
  };
}

class LocationService {
  static final LocationService _instance = LocationService._internal();
  factory LocationService() => _instance;
  LocationService._internal();

  Timer? _simTicker;
  StreamSubscription<Position>? _gpsSub;
  final _telemetryController = StreamController<GpsTelemetry>.broadcast();
  Stream<GpsTelemetry> get telemetryStream => _telemetryController.stream;

  // Fallback reference: Srinagar City Center Corridor (J&K)
  double _currentLat = 34.0837;
  double _currentLng = 74.7973;
  double _currentSpeed = 0.0;
  double _currentHeading = 110.0;
  double _currentAltitude = 1585.0;
  bool _isRealGps = false;
  final Random _rng = Random();

  GpsTelemetry get currentTelemetry => GpsTelemetry(
    latitude: _currentLat,
    longitude: _currentLng,
    speedKmh: _currentSpeed,
    heading: _currentHeading,
    altitude: _currentAltitude,
    timestamp: DateTime.now(),
    locationName: getLocationName(_currentLat, _currentLng),
    isRealGps: _isRealGps,
  );

  Future<void> startTracking() async {
    stopTracking();

    // Try real phone GPS via Geolocator first
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (serviceEnabled) {
        LocationPermission permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.whileInUse ||
            permission == LocationPermission.always) {
          try {
            final pos = await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.high,
                timeLimit: Duration(seconds: 5),
              ),
            );
            _updateFromPosition(pos);
          } catch (_) {}

          _gpsSub = Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 2,
            ),
          ).listen(
            _updateFromPosition,
            onError: (_) => _startSimulatedFallback(),
          );
          return;
        }
      }
    } catch (_) {
      // Fallback for desktop / test environments
    }

    _startSimulatedFallback();
  }

  void _updateFromPosition(Position pos) {
    _currentLat = pos.latitude;
    _currentLng = pos.longitude;
    _currentSpeed = max(0.0, pos.speed * 3.6); // m/s -> km/h
    _currentHeading = pos.heading;
    _currentAltitude = pos.altitude;
    _isRealGps = true;
    _telemetryController.add(currentTelemetry);
  }

  void _startSimulatedFallback() {
    if (_simTicker != null) return;
    _isRealGps = false;
    _currentSpeed = 36.0;
    _simTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      _currentLat += (_rng.nextDouble() - 0.48) * 0.0002;
      _currentLng += (_rng.nextDouble() - 0.48) * 0.0002;
      _currentSpeed = max(18.0, min(55.0, _currentSpeed + (_rng.nextDouble() - 0.5) * 3.0));
      _currentHeading = (_currentHeading + (_rng.nextDouble() - 0.5) * 6.0) % 360.0;
      _telemetryController.add(currentTelemetry);
    });
  }

  void stopTracking() {
    _gpsSub?.cancel();
    _gpsSub = null;
    _simTicker?.cancel();
    _simTicker = null;
  }

  void setCoordinates(double lat, double lng, {double speed = 35.0}) {
    _currentLat = lat;
    _currentLng = lng;
    _currentSpeed = speed;
    _telemetryController.add(currentTelemetry);
  }

  static String getLocationName(double lat, double lng) {
    if (lat < 33.5) return 'Jammu Tawi & Bikram Chowk Corridor';
    if (lat > 34.11) return 'Hazratbal & Nigeen Lake Sector, Srinagar';
    if (lat > 34.08) return 'Dal Gate & Boulevard Road, Srinagar';
    if (lat > 34.06) return 'Lal Chowk & Batamaloo Central, Srinagar';
    return 'Road Corridor (${lat.toStringAsFixed(3)}°N, ${lng.toStringAsFixed(3)}°E)';
  }
}
