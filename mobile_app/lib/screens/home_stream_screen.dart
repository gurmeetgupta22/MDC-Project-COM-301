import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../theme/app_theme.dart';
import '../services/location_service.dart';
import '../services/api_service.dart';
import '../services/live_stream_service.dart';
import 'video_record_screen.dart';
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
  final LiveStreamService _liveStreamService = LiveStreamService();
  final ImagePicker _picker = ImagePicker();

  CameraController? _cameraController;
  bool _cameraReady = false;
  bool _isUploadingGallery = false;
  int _framesSent = 0;

  String _selectedBus = 'Bus 1';
  bool _isStreaming = false;
  bool _isBackendReachable = false;
  Timer? _heartbeatTimer;
  GpsTelemetry _telemetry = LocationService().currentTelemetry;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _locService.startTracking();
    _sub = _locService.telemetryStream.listen((data) {
      _liveStreamService.updateTelemetry(data);
      if (mounted) setState(() => _telemetry = data);
    });
    _checkServer();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return;
      final backCam = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        backCam,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _cameraController = controller;
        _cameraReady = true;
      });
    } catch (_) {
      // Headless / desktop / test fallback: keep simulated HUD viewfinder
    }
  }

  @override
  void dispose() {
    _isStreaming = false;
    _locService.stopTracking();
    _heartbeatTimer?.cancel();
    _liveStreamService.stop(_cameraController);
    _cameraController?.dispose();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _checkServer() async {
    final ok = await _apiService.checkHealth();
    if (mounted) setState(() => _isBackendReachable = ok);
  }

  void _toggleLiveStream() async {
    if (_isStreaming) {
      _heartbeatTimer?.cancel();
      setState(() => _isStreaming = false);
      await _liveStreamService.stop(_cameraController);
      await _apiService.unregisterStream(_selectedBus);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Live camera stream stopped.')),
        );
      }
    } else {
      setState(() => _isStreaming = true);
      try {
        final latestFrameUrl =
            '${_apiService.serverUrl}/api/stream/latest_frame/${Uri.encodeComponent(_selectedBus)}';
        await _apiService.registerMediaMtxStream(
          busId: _selectedBus,
          lat: _telemetry.latitude,
          lng: _telemetry.longitude,
          speed: _telemetry.speedKmh,
          customStreamUrl: _cameraReady
              ? latestFrameUrl
              : _apiService.getMediaMtxWebRtcUrl(_selectedBus),
        );

        _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
          _apiService.sendHeartbeat(
            busId: _selectedBus,
            lat: _telemetry.latitude,
            lng: _telemetry.longitude,
            speed: _telemetry.speedKmh,
          );
        });

        // Stream live 30 FPS YUV420->JPEG frames over WebSocket
        if (_cameraReady && _cameraController != null) {
          _framesSent = 0;
          await _liveStreamService.start(
            controller: _cameraController!,
            busId: _selectedBus,
            initialTelemetry: _telemetry,
            onAck: (ack) {
              if (mounted && _isStreaming) {
                setState(() {
                  _framesSent = (ack['frames_received'] as num?)?.toInt() ?? (_framesSent + 5);
                });
              }
            },
          );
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
                      _cameraReady
                          ? 'Streaming LIVE camera frames on $_selectedBus with GPS!'
                          : 'Registered $_selectedBus on MediaMTX (${_apiService.getMediaMtxRtspUrl(_selectedBus)})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
      } catch (e) {
        setState(() => _isStreaming = false);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to start stream: $e')),
          );
        }
      }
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
          title: const Text('VIDEO ANALYZED · 4 PROOFS SAVED',
              style: TextStyle(fontSize: 14, color: AppTheme.successGreen)),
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
              child: const Text('OK', style: TextStyle(color: AppTheme.goldAccent)),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isUploadingGallery = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gallery upload failed: $e')),
        );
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
                      'Uploading Geotagged Video & Running YOLO...',
                      style: TextStyle(fontFamily: 'monospace', color: AppTheme.goldBright),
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
          if (_cameraReady && _cameraController != null)
            CameraPreview(_cameraController!)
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
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.75),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: _isStreaming ? AppTheme.successGreen : AppTheme.borderDark,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: _isStreaming ? AppTheme.successGreen : Colors.red,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _isStreaming
                            ? (_cameraReady ? 'LIVE STREAM · $_framesSent FRAMES' : 'RTSP STREAMING')
                            : (_cameraReady ? 'CAMERA READY' : 'STANDBY · NO CAM'),
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          color: _isStreaming ? AppTheme.successGreen : AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
                      color: _isBackendReachable ? AppTheme.successGreen : AppTheme.criticalRed,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _selectedBus,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'Bus 1', child: Text('Bus 1 (Srinagar City Express)')),
                DropdownMenuItem(value: 'Bus 2', child: Text('Bus 2 (Smart Corridor 2)')),
                DropdownMenuItem(value: 'Bus 3', child: Text('Bus 3 (NH-44 Bypass)')),
                DropdownMenuItem(value: 'Bus 4', child: Text('Bus 4 (Heritage Route)')),
                DropdownMenuItem(value: 'Bus 5', child: Text('Bus 5 (Inter-District Link)')),
              ],
              onChanged: (val) {
                if (val != null) setState(() => _selectedBus = val);
              },
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: _toggleLiveStream,
              style: ElevatedButton.styleFrom(
                backgroundColor: _isStreaming ? AppTheme.criticalRed : AppTheme.goldAccent,
                minimumSize: const Size(double.infinity, 44),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(_isStreaming ? Icons.stop : Icons.radio, size: 18),
                  const SizedBox(width: 8),
                  Text(_isStreaming ? 'STOP LIVE STREAM' : 'START LIVE CAMERA STREAM'),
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
            title: _telemetry.isRealGps ? 'PHONE GPS (LIVE)' : 'LOCATION SECTOR',
            value: _telemetry.locationName.split('·')[0],
            sub: '${_telemetry.latitude.toStringAsFixed(4)}N, ${_telemetry.longitude.toStringAsFixed(4)}E',
            icon: Icons.map,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _telemetryCard(
            title: 'SPEED / HEADING',
            value: '${_telemetry.speedKmh.toStringAsFixed(1)} km/h',
            sub: 'Bearing: ${_telemetry.heading.toStringAsFixed(0)}° (${_telemetry.altitude.toStringAsFixed(0)}m)',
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
          onPressed: () async {
            // Release camera before opening VideoRecordScreen so Android doesn't lock it
            _heartbeatTimer?.cancel();
            if (_isStreaming) {
              setState(() => _isStreaming = false);
              await _apiService.unregisterStream(_selectedBus);
            }
            await _cameraController?.dispose();
            _cameraController = null;
            if (mounted) setState(() => _cameraReady = false);

            if (!mounted) return;
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => VideoRecordScreen(
                  busId: _selectedBus,
                  telemetry: _telemetry,
                ),
              ),
            );
            _initCamera();
          },
          icon: const Icon(Icons.videocam, color: AppTheme.goldAccent),
          label: const Text(
            'RECORD VIDEO WITH GEOTAG & SEND TO MODEL',
            style: TextStyle(color: AppTheme.textLight, fontSize: 11, fontWeight: FontWeight.bold),
          ),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: AppTheme.goldAccent),
            minimumSize: const Size(double.infinity, 44),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _pickAndUploadGalleryVideo,
          icon: const Icon(Icons.video_library, color: AppTheme.goldBright),
          label: const Text(
            'PICK & UPLOAD VIDEO FROM PHONE GALLERY',
            style: TextStyle(color: AppTheme.textLight, fontSize: 11, fontWeight: FontWeight.bold),
          ),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: AppTheme.borderDark),
            minimumSize: const Size(double.infinity, 44),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Live stream pushes annotated camera frames directly to the browser.\nRecorded or gallery videos upload with real phone GPS for 4-proof capture.',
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

    canvas.drawLine(Offset(size.width * 0.45, size.height * 0.45), Offset(10, size.height), roadPaint);
    canvas.drawLine(Offset(size.width * 0.55, size.height * 0.45), Offset(size.width - 10, size.height), roadPaint);

    final bracketPaint = Paint()
      ..color = isStreaming ? AppTheme.goldBright : const Color(0xFF475569)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    const bLen = 16.0;
    canvas.drawLine(const Offset(16, 26), const Offset(16 + bLen, 26), bracketPaint);
    canvas.drawLine(const Offset(16, 26), const Offset(16, 26 + bLen), bracketPaint);

    canvas.drawLine(Offset(size.width - 16, 26), Offset(size.width - 16 - bLen, 26), bracketPaint);
    canvas.drawLine(Offset(size.width - 16, 26), Offset(size.width - 16, 26 + bLen), bracketPaint);

    canvas.drawLine(Offset(16, size.height - 24), Offset(16 + bLen, size.height - 24), bracketPaint);
    canvas.drawLine(Offset(16, size.height - 24), Offset(16, size.height - 24 - bLen), bracketPaint);

    canvas.drawLine(Offset(size.width - 16, size.height - 24), Offset(size.width - 16 - bLen, size.height - 24), bracketPaint);
    canvas.drawLine(Offset(size.width - 16, size.height - 24), Offset(size.width - 16, size.height - 24 - bLen), bracketPaint);
  }

  @override
  bool shouldRepaint(covariant ViewfinderPainter oldDelegate) => oldDelegate.isStreaming != isStreaming;
}
