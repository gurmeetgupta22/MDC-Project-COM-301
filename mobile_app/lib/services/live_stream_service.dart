import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;
import 'api_service.dart';
import 'location_service.dart';

class _RawFramePayload {
  final int width;
  final int height;
  final int formatRaw;
  final List<Uint8List> planes;
  final List<int> bytesPerRow;
  final List<int?> bytesPerPixel;

  _RawFramePayload({
    required this.width,
    required this.height,
    required this.formatRaw,
    required this.planes,
    required this.bytesPerRow,
    required this.bytesPerPixel,
  });
}

Uint8List? _encodeCameraFrameToJpeg(_RawFramePayload p) {
  try {
    final int w = p.width;
    final int h = p.height;
    if (w <= 0 || h <= 0 || p.planes.isEmpty) return null;

    // Target ~320px width for fast 30 FPS streaming over 4G/HTTPS tunnels
    final int step = w >= 640 ? 2 : 1;
    final int outW = w ~/ step;
    final int outH = h ~/ step;
    final outImg = img.Image(width: outW, height: outH);

    if (p.planes.length >= 3) {
      // Android YUV_420_888
      final yPlane = p.planes[0];
      final uPlane = p.planes[1];
      final vPlane = p.planes[2];
      final int yRowStride = p.bytesPerRow[0];
      final int uvRowStride = p.bytesPerRow[1];
      final int uvPixelStride = p.bytesPerPixel[1] ?? 1;

      for (int oy = 0; oy < outH; oy++) {
        final int y = oy * step;
        final int yRowOffset = y * yRowStride;
        final int uvRowOffset = (y >> 1) * uvRowStride;
        for (int ox = 0; ox < outW; ox++) {
          final int x = ox * step;
          final int yIndex = yRowOffset + x;
          final int uvIndex = uvRowOffset + (x >> 1) * uvPixelStride;
          if (yIndex >= yPlane.length || uvIndex >= uPlane.length || uvIndex >= vPlane.length) {
            continue;
          }
          final int yp = yPlane[yIndex];
          final int up = uPlane[uvIndex] - 128;
          final int vp = vPlane[uvIndex] - 128;

          final int r = (yp + (1.370705 * vp)).round().clamp(0, 255);
          final int g = (yp - (0.337633 * up) - (0.698001 * vp)).round().clamp(0, 255);
          final int b = (yp + (1.732446 * up)).round().clamp(0, 255);

          outImg.setPixelRgb(ox, oy, r, g, b);
        }
      }
    } else if (p.planes.length == 1) {
      // BGRA8888 fallback
      final bytes = p.planes[0];
      final int rowStride = p.bytesPerRow[0];
      for (int oy = 0; oy < outH; oy++) {
        final int y = oy * step;
        final int rowOffset = y * rowStride;
        for (int ox = 0; ox < outW; ox++) {
          final int x = ox * step;
          final int idx = rowOffset + x * 4;
          if (idx + 2 >= bytes.length) continue;
          outImg.setPixelRgb(ox, oy, bytes[idx + 2], bytes[idx + 1], bytes[idx]);
        }
      }
    } else {
      return null;
    }

    return Uint8List.fromList(img.encodeJpg(outImg, quality: 55));
  } catch (_) {
    return null;
  }
}

class LiveStreamService {
  final ApiService _apiService = ApiService();
  WebSocket? _ws;
  bool _running = false;
  bool _encoding = false;
  int _lastSentMs = 0;
  int _lastMetaMs = 0;
  GpsTelemetry _latestTelemetry = LocationService().currentTelemetry;

  void updateTelemetry(GpsTelemetry telemetry) {
    _latestTelemetry = telemetry;
  }

  String _buildWsIngestUrl(String busId) {
    var base = _apiService.serverUrl;
    if (base.startsWith('https://')) {
      base = base.replaceFirst('https://', 'wss://');
    } else if (base.startsWith('http://')) {
      base = base.replaceFirst('http://', 'ws://');
    }
    return '$base/ws/stream/ingest/${Uri.encodeComponent(busId)}';
  }

  Future<void> start({
    required CameraController controller,
    required String busId,
    required GpsTelemetry initialTelemetry,
    required void Function(Map<String, dynamic> ack) onAck,
  }) async {
    _running = true;
    _latestTelemetry = initialTelemetry;

    await _connectWs(busId, onAck);

    if (!controller.value.isStreamingImages) {
      await controller.startImageStream((CameraImage image) async {
        if (!_running || _encoding) return;

        // Target ~30 FPS (33ms interval)
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - _lastSentMs < 30) return;

        _encoding = true;
        try {
          final payload = _RawFramePayload(
            width: image.width,
            height: image.height,
            formatRaw: image.format.raw is int ? image.format.raw as int : 0,
            planes: image.planes.map((pl) => Uint8List.fromList(pl.bytes)).toList(),
            bytesPerRow: image.planes.map((pl) => pl.bytesPerRow).toList(),
            bytesPerPixel: image.planes.map((pl) => pl.bytesPerPixel).toList(),
          );

          final jpg = await Isolate.run(() => _encodeCameraFrameToJpeg(payload));
          if (!_running || jpg == null) return;

          _lastSentMs = DateTime.now().millisecondsSinceEpoch;

          if (_ws == null || _ws!.readyState != WebSocket.open) {
            unawaited(_connectWs(busId, onAck));
            return;
          }

          if (_lastSentMs - _lastMetaMs > 1200) {
            _lastMetaMs = _lastSentMs;
            _ws!.add(jsonEncode({
              'lat': _latestTelemetry.latitude,
              'lng': _latestTelemetry.longitude,
              'speed': _latestTelemetry.speedKmh,
            }));
          }

          _ws!.add(jpg);
        } catch (_) {
        } finally {
          _encoding = false;
        }
      });
    }
  }

  Future<void> _connectWs(
    String busId,
    void Function(Map<String, dynamic> ack) onAck,
  ) async {
    if (!_running) return;
    try {
      final url = _buildWsIngestUrl(busId);
      final ws = await WebSocket.connect(url).timeout(const Duration(seconds: 5));
      if (!_running) {
        await ws.close();
        return;
      }
      _ws = ws;
      ws.add(jsonEncode({
        'lat': _latestTelemetry.latitude,
        'lng': _latestTelemetry.longitude,
        'speed': _latestTelemetry.speedKmh,
      }));
      ws.listen(
        (msg) {
          if (msg is String) {
            try {
              final data = jsonDecode(msg) as Map<String, dynamic>;
              onAck(data);
            } catch (_) {}
          }
        },
        onDone: () {
          if (_ws == ws) _ws = null;
        },
        onError: (_) {
          if (_ws == ws) _ws = null;
        },
      );
    } catch (_) {
      _ws = null;
    }
  }

  Future<void> stop(CameraController? controller) async {
    _running = false;
    try {
      if (controller != null &&
          controller.value.isInitialized &&
          controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
  }
}
