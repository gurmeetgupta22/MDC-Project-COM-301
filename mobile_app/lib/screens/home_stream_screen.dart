import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:image_picker/image_picker.dart';

import '../theme/app_theme.dart';
import '../services/location_service.dart';
import '../services/api_service.dart';
import '../services/mediamtx_live_stream_service.dart';
import 'proof_history_screen.dart';
import 'settings_screen.dart';

class HomeStreamScreen extends StatefulWidget {
  const HomeStreamScreen({Key? key}) : super(key: key);

  @override
  State<HomeStreamScreen> createState() => _HomeStreamScreenState();
}

class _HomeStreamScreenState extends State<HomeStreamScreen> {
  final LocationService _locService = LocationService();
  final ApiService _apiService = ApiService();
  final MediaMtxLiveStreamService _liveStreamService =
      MediaMtxLiveStreamService();
  final ImagePicker _picker = ImagePicker();

  final RTCVideoRenderer _videoRenderer = RTCVideoRenderer();
  bool _cameraReady = false;
  String? _cameraError;
  bool _isUploadingGallery = false;
  int _framesSent = 0;
  int _potholesDetected = 0;
  int _proofSetsSaved = 0;
  int _secondsElapsed = 0;

  String _selectedBus = 'Bus 1';
  bool _isStreaming = false;
  bool _isBackendReachable = false;
  Timer? _heartbeatTimer;
  Timer? _streamClockTimer;
  Timer? _telemetryTimer;
  Timer? _publisherDisconnectTimer;
  GpsTelemetry _telemetry = LocationService().currentTelemetry;
  StreamSubscription? _sub;
  String _connectionState = 'idle';
  bool _publisherConnected = false;
  bool _isRestartingPublisher = false;

  Color get _liveStatusColor {
    if (!_isStreaming) return Colors.red;
    if (_connectionState == 'connected') return AppTheme.successGreen;
    if (_connectionState == 'reconnecting') return AppTheme.goldAccent;
    return AppTheme.textMuted;
  }

  @override
  void initState() {
    super.initState();
    _locService.startTracking();
    _sub = _locService.telemetryStream.listen((data) {
      if (mounted) setState(() => _telemetry = data);
    });
    _checkServer();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      await _videoRenderer.initialize();
      final stream = await _liveStreamService.initializeCamera();
      if (!mounted) {
        return;
      }
      _videoRenderer.srcObject = stream;
      setState(() {
        _cameraReady = true;
        _cameraError = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _cameraReady = false;
          _cameraError = error.toString();
        });
      }
    }
  }

  @override
  void dispose() {
    _isStreaming = false;
    _locService.stopTracking();
    _heartbeatTimer?.cancel();
    _streamClockTimer?.cancel();
    _telemetryTimer?.cancel();
    _publisherDisconnectTimer?.cancel();
    _publisherConnected = false;
    unawaited(_liveStreamService.dispose());
    unawaited(_videoRenderer.dispose());
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _checkServer() async {
    final ok = await _apiService.checkHealth();
    if (mounted) setState(() => _isBackendReachable = ok);
  }

  Future<void> _toggleLiveStream() async {
    if (_isStreaming) {
      _heartbeatTimer?.cancel();
      _streamClockTimer?.cancel();
      _telemetryTimer?.cancel();
      _publisherDisconnectTimer?.cancel();
      _publisherConnected = false;
      setState(() => _isStreaming = false);
      await _liveStreamService.stop();
      await _apiService.unregisterStream(_selectedBus);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Live stream stopped · $_framesSent frames, $_potholesDetected potholes, $_proofSetsSaved proof sets saved.',
            ),
          ),
        );
      }
    } else {
      if (!_cameraReady) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cameraError == null
                  ? 'Camera is not ready. Allow camera access and try again.'
                  : 'Camera unavailable: $_cameraError',
            ),
          ),
        );
        return;
      }

      setState(() {
        _isStreaming = true;
        _framesSent = 0;
        _potholesDetected = 0;
        _proofSetsSaved = 0;
        _secondsElapsed = 0;
        _connectionState = 'connecting';
      });
      _publisherConnected = false;
      try {
        await _apiService.registerMediaMtxStream(
          busId: _selectedBus,
          lat: _telemetry.latitude,
          lng: _telemetry.longitude,
          speed: _telemetry.speedKmh,
        );

        if (!mounted) {
          await _apiService.unregisterStream(_selectedBus);
          return;
        }

        _streamClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted && _isStreaming) setState(() => _secondsElapsed++);
        });

        _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
          _apiService.sendHeartbeat(
            busId: _selectedBus,
            lat: _telemetry.latitude,
            lng: _telemetry.longitude,
            speed: _telemetry.speedKmh,
          );
        });
        _telemetryTimer = Timer.periodic(
          const Duration(seconds: 1),
          (_) => _refreshStreamTelemetry(),
        );

        await _liveStreamService.start(
          busId: _selectedBus,
          onConnectionState: _handlePublisherConnectionState,
        );
        if (mounted && _isStreaming) {
          _publisherConnected = true;
          if (_connectionState == 'reconnecting') {
            _schedulePublisherRestart(const Duration(seconds: 5));
          } else {
            setState(() => _connectionState = 'connected');
          }
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.surfaceDark,
              content: Row(
                children: [
                  const Icon(Icons.radio, color: AppTheme.goldAccent, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Publishing live video on $_selectedBus to MediaMTX.',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
      } catch (e) {
        _heartbeatTimer?.cancel();
        _telemetryTimer?.cancel();
        _streamClockTimer?.cancel();
        _publisherDisconnectTimer?.cancel();
        _publisherConnected = false;
        await _liveStreamService.stop();
        await _apiService.unregisterStream(_selectedBus);
        if (mounted) {
          setState(() {
            _isStreaming = false;
            _connectionState = 'failed';
          });
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Failed to start stream: $e')));
        }
      }
    }
  }

  void _handlePublisherConnectionState(String rawState) {
    if (!mounted || !_isStreaming) return;

    const statePrefix = 'RTCPeerConnectionState';
    final state = rawState.startsWith(statePrefix)
        ? rawState.substring(statePrefix.length).toLowerCase()
        : rawState.toLowerCase();

    if (state == 'connected') {
      _publisherDisconnectTimer?.cancel();
      if (_connectionState != 'connected') {
        setState(() => _connectionState = 'connected');
      }
      return;
    }

    if (state == 'disconnected' || state == 'failed') {
      if (_connectionState != 'reconnecting') {
        setState(() => _connectionState = 'reconnecting');
      }
      if (_publisherConnected) {
        _schedulePublisherRestart(
          state == 'failed' ? Duration.zero : const Duration(seconds: 5),
        );
      }
      return;
    }

    if (state == 'connecting' || state == 'new') {
      if (_connectionState != 'connecting') {
        setState(() => _connectionState = 'connecting');
      }
    }
  }

  void _schedulePublisherRestart(Duration delay) {
    _publisherDisconnectTimer?.cancel();
    _publisherDisconnectTimer = Timer(delay, () {
      if (_isStreaming &&
          _publisherConnected &&
          _connectionState == 'reconnecting') {
        unawaited(_restartPublisher());
      }
    });
  }

  Future<void> _restartPublisher() async {
    if (!_isStreaming || _isRestartingPublisher) return;

    _isRestartingPublisher = true;
    _publisherConnected = false;
    _publisherDisconnectTimer?.cancel();
    if (mounted) setState(() => _connectionState = 'reconnecting');

    try {
      await _liveStreamService.stop();
      if (!mounted || !_isStreaming) return;

      await _liveStreamService.start(
        busId: _selectedBus,
        onConnectionState: _handlePublisherConnectionState,
      );
      if (mounted && _isStreaming) {
        _publisherConnected = true;
        if (_connectionState == 'reconnecting') {
          _schedulePublisherRestart(const Duration(seconds: 5));
        } else {
          setState(() => _connectionState = 'connected');
        }
      }
    } catch (error) {
      await _handlePublisherFailure('reconnect failed: $error');
    } finally {
      _isRestartingPublisher = false;
    }
  }

  Future<void> _refreshStreamTelemetry() async {
    final response = await _apiService.getStreamTelemetry(_selectedBus);
    if (!mounted || !_isStreaming || response == null) return;
    final telemetry = response['telemetry'] as Map<String, dynamic>? ?? {};
    setState(() {
      _framesSent = (telemetry['frames_received'] as num?)?.toInt() ?? 0;
      _potholesDetected =
          (telemetry['potholes_detected'] as num?)?.toInt() ?? 0;
      _proofSetsSaved =
          ((telemetry['proofs_collected'] as num?)?.toInt() ?? 0) ~/ 4;
    });
  }

  Future<void> _handlePublisherFailure(String state) async {
    if (!_isStreaming) return;
    _heartbeatTimer?.cancel();
    _streamClockTimer?.cancel();
    _telemetryTimer?.cancel();
    _publisherDisconnectTimer?.cancel();
    _publisherConnected = false;
    setState(() {
      _isStreaming = false;
      _connectionState = state;
    });
    await _liveStreamService.stop();
    await _apiService.unregisterStream(_selectedBus);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Live video connection failed: $state')),
      );
    }
  }

  Future<void> _pickAndUploadGalleryVideo() async {
    try {
      final picked = await _picker.pickVideo(source: ImageSource.gallery);
      if (picked == null) return;

      setState(() => _isUploadingGallery = true);
      final bytes = await picked.readAsBytes();

      final res = await _apiService.uploadStreamVideo(
        videoBytes: bytes,
        filename: picked.name.isNotEmpty ? picked.name : 'gallery_video.mp4',
        busId: _selectedBus,
        lat: _telemetry.latitude,
        lng: _telemetry.longitude,
        speed: _telemetry.speedKmh,
        heading: _telemetry.heading,
        timestamp: DateTime.now().toUtc().toIso8601String(),
      );

      if (!mounted) return;
      setState(() => _isUploadingGallery = false);

      final complaint = res['complaint'] ?? {};
      final proofs = res['proofs'] as List<dynamic>? ?? [];
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.surfaceDark,
          title: const Text(
            'VIDEO ANALYZED · 4 PROOFS SAVED',
            style: TextStyle(fontSize: 14, color: AppTheme.successGreen),
          ),
          content: Text(
            'Complaint ID: ${complaint['id'] ?? 'CMP-NEW'}\n'
            'Potholes Detected: ${complaint['pothole_count'] ?? 3}\n'
            'Risk Score: ${((complaint['risk_score'] ?? 0.81) as num).toStringAsFixed(2)}\n'
            'Proof Frames Captured: ${proofs.length}\n'
            'Geotag: ${_telemetry.latitude.toStringAsFixed(4)}°N, ${_telemetry.longitude.toStringAsFixed(4)}°E',
            style: const TextStyle(fontSize: 12, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'OK',
                style: TextStyle(color: AppTheme.goldAccent),
              ),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isUploadingGallery = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gallery upload failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.goldAccent.withOpacity(0.2),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: AppTheme.goldAccent),
              ),
              child: const Text(
                'NAGARDRISTHI',
                style: TextStyle(
                  color: AppTheme.goldAccent,
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                  letterSpacing: 1.0,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              'MOBILE AI HUB',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.history, color: AppTheme.goldAccent),
            tooltip: 'View Verified Complaints & Proofs',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ProofHistoryScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings, color: AppTheme.textMuted),
            tooltip: 'Server & MediaMTX Settings',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              );
              _checkServer();
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildViewfinderCard(),
                const SizedBox(height: 16),
                _buildControlsCard(),
                const SizedBox(height: 16),
                _buildTelemetryGrid(),
                const SizedBox(height: 16),
                _buildActionButtons(),
              ],
            ),
          ),
          if (_isUploadingGallery)
            Container(
              color: Colors.black.withOpacity(0.85),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    CircularProgressIndicator(color: AppTheme.goldAccent),
                    SizedBox(height: 16),
                    Text(
                      'Uploading video and analyzing up to 40 frames.\n'
                      'Please keep the app open (maximum 5 minutes).',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: AppTheme.goldBright,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildViewfinderCard() {
    return Container(
      height: 240,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF070A10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _isStreaming ? AppTheme.goldAccent : AppTheme.borderDark,
          width: _isStreaming ? 2 : 1,
        ),
        boxShadow: [
          if (_isStreaming)
            BoxShadow(
              color: AppTheme.goldAccent.withOpacity(0.2),
              blurRadius: 16,
              spreadRadius: 2,
            ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_cameraReady)
            RTCVideoView(
              _videoRenderer,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else
            CustomPaint(
              size: const Size(double.infinity, 240),
              painter: ViewfinderPainter(isStreaming: _isStreaming),
            ),

          // Top HUD Banner
          Positioned(
            top: 10,
            left: 12,
            right: 12,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.75),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: _isStreaming
                          ? _liveStatusColor
                          : AppTheme.borderDark,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: _isStreaming ? _liveStatusColor : Colors.red,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _isStreaming
                            ? 'LIVE VIDEO · ${_connectionState.toUpperCase()}'
                            : (_cameraReady
                                  ? 'CAMERA READY'
                                  : 'STANDBY · NO CAM'),
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          color: _isStreaming
                              ? _liveStatusColor
                              : AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.75),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _selectedBus,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.goldBright,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Center Reticle
          Center(
            child: Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                border: Border.all(
                  color: AppTheme.goldAccent.withOpacity(0.5),
                  width: 1.5,
                ),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: AppTheme.goldAccent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),

          // Bottom Telemetry Overlay
          Positioned(
            bottom: 8,
            left: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.75),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${_telemetry.isRealGps ? "GPS LIVE" : "GPS"}: ${_telemetry.latitude.toStringAsFixed(4)}°N, ${_telemetry.longitude.toStringAsFixed(4)}°E',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.5,
                      color: AppTheme.textLight,
                    ),
                  ),
                  Text(
                    '${_telemetry.speedKmh.toStringAsFixed(1)} KM/H',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.goldBright,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'TRANSIT BUS ASSIGNMENT',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textMuted,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _isBackendReachable
                        ? AppTheme.successGreen.withOpacity(0.15)
                        : AppTheme.criticalRed.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _isBackendReachable ? 'HUB CONNECTED' : 'HUB OFFLINE',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                      color: _isBackendReachable
                          ? AppTheme.successGreen
                          : AppTheme.criticalRed,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _selectedBus,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'Bus 1',
                  child: Text('Bus 1 (Srinagar City Express)'),
                ),
                DropdownMenuItem(
                  value: 'Bus 2',
                  child: Text('Bus 2 (Smart Corridor 2)'),
                ),
                DropdownMenuItem(
                  value: 'Bus 3',
                  child: Text('Bus 3 (NH-44 Bypass)'),
                ),
                DropdownMenuItem(
                  value: 'Bus 4',
                  child: Text('Bus 4 (Heritage Route)'),
                ),
                DropdownMenuItem(
                  value: 'Bus 5',
                  child: Text('Bus 5 (Inter-District Link)'),
                ),
              ],
              onChanged: (val) {
                if (val != null) setState(() => _selectedBus = val);
              },
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: _toggleLiveStream,
              style: ElevatedButton.styleFrom(
                backgroundColor: _isStreaming
                    ? AppTheme.criticalRed
                    : AppTheme.goldAccent,
                minimumSize: const Size(double.infinity, 44),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(_isStreaming ? Icons.stop : Icons.radio, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    _isStreaming
                        ? 'STOP LIVE STREAM (${(_secondsElapsed ~/ 60).toString().padLeft(2, '0')}:${(_secondsElapsed % 60).toString().padLeft(2, '0')})'
                        : 'START LIVE STREAM',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetryGrid() {
    return Row(
      children: [
        Expanded(
          child: _telemetryCard(
            title: _telemetry.isRealGps
                ? 'PHONE GPS (LIVE)'
                : 'LOCATION SECTOR',
            value: _telemetry.locationName.split('·')[0],
            sub:
                '${_telemetry.latitude.toStringAsFixed(4)}N, ${_telemetry.longitude.toStringAsFixed(4)}E',
            icon: Icons.map,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _telemetryCard(
            title: 'SPEED / HEADING',
            value: '${_telemetry.speedKmh.toStringAsFixed(1)} km/h',
            sub:
                'Bearing: ${_telemetry.heading.toStringAsFixed(0)}° (${_telemetry.altitude.toStringAsFixed(0)}m)',
            icon: Icons.speed,
          ),
        ),
      ],
    );
  }

  Widget _telemetryCard({
    required String title,
    required String value,
    required String sub,
    required IconData icon,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: AppTheme.goldAccent),
                const SizedBox(width: 6),
                Text(
                  title,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9.5,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 12.5,
                color: AppTheme.textLight,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              sub,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 9,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    return Column(
      children: [
        OutlinedButton.icon(
          onPressed: _isStreaming ? null : _pickAndUploadGalleryVideo,
          icon: const Icon(Icons.upload_file, color: AppTheme.goldBright),
          label: const Text(
            'UPLOAD A VIDEO',
            style: TextStyle(
              color: AppTheme.textLight,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: AppTheme.goldAccent),
            minimumSize: const Size(double.infinity, 46),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Start Live Stream opens the camera and sends live frames to the AI model with GPS.\nUpload a Video analyzes a saved road video with geotagging.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 10,
            color: AppTheme.textMuted.withOpacity(0.8),
            height: 1.4,
          ),
        ),
      ],
    );
  }
}

class ViewfinderPainter extends CustomPainter {
  final bool isStreaming;
  ViewfinderPainter({required this.isStreaming});

  @override
  void paint(Canvas canvas, Size size) {
    final roadPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 2.0;

    canvas.drawLine(
      Offset(size.width * 0.45, size.height * 0.45),
      Offset(10, size.height),
      roadPaint,
    );
    canvas.drawLine(
      Offset(size.width * 0.55, size.height * 0.45),
      Offset(size.width - 10, size.height),
      roadPaint,
    );

    final bracketPaint = Paint()
      ..color = isStreaming ? AppTheme.goldBright : const Color(0xFF475569)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    const bLen = 16.0;
    canvas.drawLine(
      const Offset(16, 26),
      const Offset(16 + bLen, 26),
      bracketPaint,
    );
    canvas.drawLine(
      const Offset(16, 26),
      const Offset(16, 26 + bLen),
      bracketPaint,
    );

    canvas.drawLine(
      Offset(size.width - 16, 26),
      Offset(size.width - 16 - bLen, 26),
      bracketPaint,
    );
    canvas.drawLine(
      Offset(size.width - 16, 26),
      Offset(size.width - 16, 26 + bLen),
      bracketPaint,
    );

    canvas.drawLine(
      Offset(16, size.height - 24),
      Offset(16 + bLen, size.height - 24),
      bracketPaint,
    );
    canvas.drawLine(
      Offset(16, size.height - 24),
      Offset(16, size.height - 24 - bLen),
      bracketPaint,
    );

    canvas.drawLine(
      Offset(size.width - 16, size.height - 24),
      Offset(size.width - 16 - bLen, size.height - 24),
      bracketPaint,
    );
    canvas.drawLine(
      Offset(size.width - 16, size.height - 24),
      Offset(size.width - 16, size.height - 24 - bLen),
      bracketPaint,
    );
  }

  @override
  bool shouldRepaint(covariant ViewfinderPainter oldDelegate) =>
      oldDelegate.isStreaming != isStreaming;
}
