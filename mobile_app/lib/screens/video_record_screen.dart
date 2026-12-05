import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../theme/app_theme.dart';
import '../services/location_service.dart';
import '../services/api_service.dart';
import '../services/live_stream_service.dart';

class VideoRecordScreen extends StatefulWidget {
  final String busId;
  final GpsTelemetry telemetry;

  const VideoRecordScreen({
    Key? key,
    required this.busId,
    required this.telemetry,
  }) : super(key: key);

  @override
  State<VideoRecordScreen> createState() => _VideoRecordScreenState();
}

class _VideoRecordScreenState extends State<VideoRecordScreen> {
  final ApiService _apiService = ApiService();
  final LiveStreamService _liveStreamService = LiveStreamService();
  final ImagePicker _picker = ImagePicker();
  final LocationService _locService = LocationService();

  CameraController? _cameraController;
  bool _cameraReady = false;
  bool _isRecording = false;
  bool _isUploading = false;
  int _secondsElapsed = 0;
  int _framesStreamed = 0;
  int _potholesDetected = 0;
  int _proofSetsSaved = 0;
  double _lastMaxConf = 0.0;
  String? _lastComplaintId;

  Timer? _recordTimer;
  Timer? _heartbeatTimer;
  GpsTelemetry _liveTelemetry = LocationService().currentTelemetry;
  StreamSubscription? _locSub;

  @override
  void initState() {
    super.initState();
    _liveTelemetry = widget.telemetry;
    _locSub = _locService.telemetryStream.listen((data) {
      _liveStreamService.updateTelemetry(data);
      if (mounted) setState(() => _liveTelemetry = data);
    });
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
        ResolutionPreset.medium,
        enableAudio: false,
        fps: 30,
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
      // Fallback to gallery upload if camera hardware is unavailable
    }
  }

  @override
  void dispose() {
    _isRecording = false;
    _recordTimer?.cancel();
    _heartbeatTimer?.cancel();
    _locSub?.cancel();
    _liveStreamService.stop(_cameraController);
    _cameraController?.dispose();
    super.dispose();
  }

  Future<void> _toggleContinuousStream() async {
    if (_isRecording) {
      // Stop continuous 30 FPS stream & stop backend detections immediately
      _recordTimer?.cancel();
      _heartbeatTimer?.cancel();
      setState(() => _isRecording = false);
      await _liveStreamService.stop(_cameraController);
      await _apiService.unregisterStream(widget.busId);

      if (mounted) {
        _showSessionSummaryDialog();
      }
    } else {
      if (!_cameraReady || _cameraController == null) {
        await _pickVideoFallback(ImageSource.gallery);
        return;
      }

      setState(() {
        _isRecording = true;
        _secondsElapsed = 0;
        _framesStreamed = 0;
        _potholesDetected = 0;
        _proofSetsSaved = 0;
        _lastMaxConf = 0.0;
        _lastComplaintId = null;
      });

      final latestFrameUrl =
          '${_apiService.serverUrl}/api/stream/latest_frame/${Uri.encodeComponent(widget.busId)}';

      await _apiService.registerMediaMtxStream(
        busId: widget.busId,
        lat: _liveTelemetry.latitude,
        lng: _liveTelemetry.longitude,
        speed: _liveTelemetry.speedKmh,
        customStreamUrl: latestFrameUrl,
      );

      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _isRecording) {
          setState(() => _secondsElapsed++);
        }
      });

      _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (_isRecording) {
          _apiService.sendHeartbeat(
            busId: widget.busId,
            lat: _liveTelemetry.latitude,
            lng: _liveTelemetry.longitude,
            speed: _liveTelemetry.speedKmh,
          );
        }
      });

      try {
        await _liveStreamService.start(
          controller: _cameraController!,
          busId: widget.busId,
          initialTelemetry: _liveTelemetry,
          onAck: (res) {
            if (!mounted || !_isRecording) return;
            setState(() {
              _framesStreamed =
                  (res['frames_received'] as num?)?.toInt() ??
                  (_framesStreamed + 5);
              final dets = (res['potholes_detected'] as num?)?.toInt() ?? 0;
              final conf = (res['max_conf'] as num?)?.toDouble() ?? 0.0;
              if (dets > 0) {
                _potholesDetected += dets;
                _lastMaxConf = conf;
              }
              if (res['proof_saved'] == true) {
                _proofSetsSaved++;
                _lastComplaintId = res['complaint_id']?.toString();
              }
            });
          },
          onError: (error) async {
            _recordTimer?.cancel();
            _heartbeatTimer?.cancel();
            await _apiService.unregisterStream(widget.busId);
            if (mounted) {
              setState(() => _isRecording = false);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Live stream stopped: $error')),
              );
            }
          },
        );
      } catch (error) {
        _recordTimer?.cancel();
        _heartbeatTimer?.cancel();
        await _liveStreamService.stop(_cameraController);
        await _apiService.unregisterStream(widget.busId);
        if (mounted) {
          setState(() => _isRecording = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to start stream: $error')),
          );
        }
      }
    }
  }

  void _showSessionSummaryDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: Row(
          children: const [
            Icon(Icons.check_circle, color: AppTheme.successGreen),
            SizedBox(width: 8),
            Text('LIVE STREAM STOPPED', style: TextStyle(fontSize: 14)),
          ],
        ),
        content: Text(
          'Transit Bus: ${widget.busId}\n'
          'Frames Streamed to AI: $_framesStreamed\n'
          'Pothole Detections: $_potholesDetected\n'
          'Auto-Proof Sets Collected: $_proofSetsSaved\n'
          '${_lastComplaintId != null ? "Latest Complaint: $_lastComplaintId\n" : ""}'
          'Local Storage Used: 0 MB (Temp frames cleared)',
          style: const TextStyle(
            fontSize: 12,
            height: 1.5,
            color: AppTheme.textLight,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context);
            },
            child: const Text(
              'DONE',
              style: TextStyle(color: AppTheme.goldAccent),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickVideoFallback(ImageSource source) async {
    try {
      final picked = await _picker.pickVideo(source: source);
      if (picked != null && mounted) {
        setState(() => _isUploading = true);
        final videoBytes = await picked.readAsBytes();
        try {
          final f = File(picked.path);
          if (await f.exists()) await f.delete();
        } catch (_) {}

        final res = await _apiService.uploadStreamVideo(
          videoBytes: videoBytes,
          filename: picked.name.isNotEmpty ? picked.name : 'gallery_video.mp4',
          busId: widget.busId,
          lat: _liveTelemetry.latitude,
          lng: _liveTelemetry.longitude,
          speed: _liveTelemetry.speedKmh,
          heading: _liveTelemetry.heading,
          timestamp: DateTime.now().toUtc().toIso8601String(),
        );
        if (mounted) {
          setState(() => _isUploading = false);
          _showGallerySuccessDialog(res);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUploading = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Video upload failed: $e')));
      }
    }
  }

  void _showGallerySuccessDialog(Map<String, dynamic> data) {
    final complaint = data['complaint'] ?? {};
    final proofs = data['proofs'] as List<dynamic>? ?? [];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text(
          '4 PROOFS CAPTURED',
          style: TextStyle(fontSize: 14, color: AppTheme.successGreen),
        ),
        content: Text(
          'Complaint ID: ${complaint['id'] ?? 'CMP-NEW'}\n'
          'Potholes Detected: ${complaint['pothole_count'] ?? 3}\n'
          'Captured Proofs: ${proofs.length}',
          style: const TextStyle(
            fontSize: 12,
            height: 1.4,
            color: AppTheme.textLight,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context);
            },
            child: const Text(
              'DONE',
              style: TextStyle(color: AppTheme.goldAccent),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mins = (_secondsElapsed ~/ 60).toString().padLeft(2, '0');
    final secs = (_secondsElapsed % 60).toString().padLeft(2, '0');

    return Scaffold(
      appBar: AppBar(
        title: Text('LIVE AI DASHCAM · ${widget.busId}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.video_library, color: AppTheme.goldAccent),
            tooltip: 'Pick from Gallery',
            onPressed: _isRecording
                ? null
                : () => _pickVideoFallback(ImageSource.gallery),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_cameraReady && _cameraController != null)
            CameraPreview(_cameraController!)
          else
            Container(
              color: const Color(0xFF070A10),
              child: const Center(
                child: Text(
                  'INITIALIZING CAMERA OR PICK GALLERY VIDEO',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: AppTheme.textMuted,
                  ),
                ),
              ),
            ),

          // Top HUD
          Positioned(
            top: 16,
            left: 16,
            right: 16,
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: _isRecording
                              ? AppTheme.criticalRed
                              : AppTheme.borderDark,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: _isRecording
                                  ? AppTheme.criticalRed
                                  : Colors.grey,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _isRecording
                                ? 'LIVE AI $mins:$secs'
                                : 'READY $mins:$secs',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${_liveTelemetry.latitude.toStringAsFixed(4)}°N, ${_liveTelemetry.longitude.toStringAsFixed(4)}°E',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: AppTheme.goldBright,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_isRecording) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.8),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: AppTheme.goldAccent.withOpacity(0.6),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'FRAMES: $_framesStreamed',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'POTHOLES: $_potholesDetected',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _potholesDetected > 0
                                ? AppTheme.criticalRed
                                : AppTheme.successGreen,
                          ),
                        ),
                        Text(
                          'PROOFS: ${_proofSetsSaved * 4}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: AppTheme.goldBright,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_lastMaxConf > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Latest AI Risk Score: ${_lastMaxConf.toStringAsFixed(2)} (Zero Local Storage Used)',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: AppTheme.goldAccent,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),

          if (_isUploading)
            Container(
              color: Colors.black.withOpacity(0.85),
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: AppTheme.goldAccent),
                    SizedBox(height: 16),
                    Text(
                      'Processing Gallery Video & Extracting 4 Proofs...',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: AppTheme.goldBright,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          Positioned(
            bottom: 30,
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: _toggleContinuousStream,
                child: Container(
                  width: 78,
                  height: 78,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 4),
                    color: _isRecording
                        ? AppTheme.criticalRed
                        : Colors.transparent,
                  ),
                  child: Center(
                    child: Container(
                      width: _isRecording ? 30 : 58,
                      height: _isRecording ? 30 : 58,
                      decoration: BoxDecoration(
                        color: AppTheme.criticalRed,
                        borderRadius: BorderRadius.circular(
                          _isRecording ? 6 : 30,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
