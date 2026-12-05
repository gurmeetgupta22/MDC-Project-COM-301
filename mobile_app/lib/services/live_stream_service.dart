import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import 'api_service.dart';
import 'location_service.dart';

class RawFramePayload {
  final int width;
  final int height;
  final List<Uint8List> planes;
  final List<int> bytesPerRow;
  final List<int?> bytesPerPixel;

  RawFramePayload({
    required this.width,
    required this.height,
    required this.planes,
    required this.bytesPerRow,
    required this.bytesPerPixel,
  });
}

Uint8List? encodeCameraFrameToJpeg(RawFramePayload p) {
  try {
    final int w = p.width;
    final int h = p.height;
    if (w <= 0 || h <= 0 || p.planes.isEmpty) return null;

    if (p.planes.length == 1 &&
        p.planes[0].length > 2 &&
        p.planes[0][0] == 0xFF &&
        p.planes[0][1] == 0xD8) {
      return p.planes[0];
    }

    final int outW = w > 320 ? 320 : w;
    final int outH = (h * outW / w).round();
    final xSamples = List<int>.generate(outW, (x) => x * w ~/ outW);
    final ySamples = List<int>.generate(outH, (y) => y * h ~/ outH);
    final rgbBytes = Uint8List(outW * outH * 3);

    if (p.planes.length >= 3) {
      final yPlane = p.planes[0];
      final uPlane = p.planes[1];
      final vPlane = p.planes[2];
      final int yRowStride = p.bytesPerRow[0];
      final int uvRowStride = p.bytesPerRow[1];
      final int uvPixelStride = p.bytesPerPixel[1] ?? 1;

      for (int oy = 0; oy < outH; oy++) {
        final int y = ySamples[oy];
        final int yRowOffset = y * yRowStride;
        final int uvRowOffset = (y >> 1) * uvRowStride;
        for (int ox = 0; ox < outW; ox++) {
          final int x = xSamples[ox];
          final int yIndex = yRowOffset + x;
          final int uvIndex = uvRowOffset + (x >> 1) * uvPixelStride;
          if (yIndex >= yPlane.length ||
              uvIndex >= uPlane.length ||
              uvIndex >= vPlane.length) {
            continue;
          }
          final int yp = yPlane[yIndex];
          final int up = uPlane[uvIndex] - 128;
          final int vp = vPlane[uvIndex] - 128;
          final int pixelOffset = (oy * outW + ox) * 3;
          rgbBytes[pixelOffset] = (yp + ((351 * vp) >> 8)).clamp(0, 255);
          rgbBytes[pixelOffset + 1] = (yp - ((86 * up + 179 * vp) >> 8)).clamp(
            0,
            255,
          );
          rgbBytes[pixelOffset + 2] = (yp + ((443 * up) >> 8)).clamp(0, 255);
        }
      }
    } else if (p.planes.length == 2) {
      final yPlane = p.planes[0];
      final uvPlane = p.planes[1];
      final int yRowStride = p.bytesPerRow[0];
      final int uvRowStride = p.bytesPerRow[1];

      for (int oy = 0; oy < outH; oy++) {
        final int y = ySamples[oy];
        final int yRowOffset = y * yRowStride;
        final int uvRowOffset = (y >> 1) * uvRowStride;
        for (int ox = 0; ox < outW; ox++) {
          final int x = xSamples[ox];
          final int yIndex = yRowOffset + x;
          final int uvIndex = uvRowOffset + ((x >> 1) * 2);
          if (yIndex >= yPlane.length || uvIndex + 1 >= uvPlane.length) {
            continue;
          }
          final int yp = yPlane[yIndex];
          final int vp = uvPlane[uvIndex] - 128;
          final int up = uvPlane[uvIndex + 1] - 128;
          final int pixelOffset = (oy * outW + ox) * 3;
          rgbBytes[pixelOffset] = (yp + ((351 * vp) >> 8)).clamp(0, 255);
          rgbBytes[pixelOffset + 1] = (yp - ((86 * up + 179 * vp) >> 8)).clamp(
            0,
            255,
          );
          rgbBytes[pixelOffset + 2] = (yp + ((443 * up) >> 8)).clamp(0, 255);
        }
      }
    } else if (p.planes.length == 1) {
      final bytes = p.planes[0];
      final int rowStride = p.bytesPerRow[0];
      for (int oy = 0; oy < outH; oy++) {
        final int y = ySamples[oy];
        final int rowOffset = y * rowStride;
        for (int ox = 0; ox < outW; ox++) {
          final int x = xSamples[ox];
          final int idx = rowOffset + x * 4;
          if (idx + 2 >= bytes.length) continue;
          final int pixelOffset = (oy * outW + ox) * 3;
          rgbBytes[pixelOffset] = bytes[idx + 2];
          rgbBytes[pixelOffset + 1] = bytes[idx + 1];
          rgbBytes[pixelOffset + 2] = bytes[idx];
        }
      }
    } else {
      return null;
    }

    final outImg = img.Image.fromBytes(
      width: outW,
      height: outH,
      bytes: rgbBytes.buffer,
      numChannels: 3,
    );
    return Uint8List.fromList(img.encodeJpg(outImg, quality: 45));
  } catch (error, stackTrace) {
    Error.throwWithStackTrace(error, stackTrace);
  }
}

void _cameraFrameEncoderWorker(List<Object?> startupMessage) {
  final readyPort = startupMessage[0] as SendPort;
  final responsePort = startupMessage[1] as SendPort;
  final commands = ReceivePort();
  readyPort.send(commands.sendPort);

  commands.listen((message) {
    if (message == null) {
      commands.close();
      return;
    }

    final request = message as List<Object?>;
    final requestId = request[0] as int;
    final payload = request[1] as RawFramePayload;
    try {
      responsePort.send([requestId, encodeCameraFrameToJpeg(payload)]);
    } catch (error) {
      responsePort.send([requestId, null, error.toString()]);
    }
  });
}

class CameraFrameEncoder {
  Isolate? _isolate;
  SendPort? _commandPort;
  ReceivePort? _responses;
  ReceivePort? _errors;
  StreamSubscription<dynamic>? _responseSubscription;
  StreamSubscription<dynamic>? _errorSubscription;
  final Map<int, Completer<Uint8List?>> _pending = {};
  int _nextRequestId = 0;

  Future<void> start() async {
    if (_commandPort != null) return;

    final ready = ReceivePort();
    final responses = ReceivePort();
    final errors = ReceivePort();
    _responses = responses;
    _errors = errors;
    _responseSubscription = responses.listen(_handleResponse);
    _errorSubscription = errors.listen(_handleWorkerError);

    try {
      _isolate = await Isolate.spawn<List<Object?>>(
        _cameraFrameEncoderWorker,
        [ready.sendPort, responses.sendPort],
        onError: errors.sendPort,
        debugName: 'camera-frame-encoder',
      );
      _commandPort =
          await ready.first.timeout(const Duration(seconds: 5)) as SendPort;
    } catch (_) {
      await stop();
      rethrow;
    } finally {
      ready.close();
    }
  }

  Future<Uint8List?> encode(RawFramePayload payload) {
    final commandPort = _commandPort;
    if (commandPort == null) {
      throw StateError('Camera frame encoder has not started.');
    }

    final requestId = _nextRequestId++;
    final completer = Completer<Uint8List?>();
    _pending[requestId] = completer;
    try {
      commandPort.send([requestId, payload]);
    } catch (error) {
      _pending.remove(requestId);
      completer.completeError(error);
    }
    return completer.future;
  }

  void _handleResponse(dynamic message) {
    if (message is! List<Object?> || message.length < 2 || message[0] is! int) {
      _failPending(StateError('Invalid response from camera frame encoder.'));
      return;
    }

    final completer = _pending.remove(message[0] as int);
    if (completer == null) return;
    if (message.length > 2) {
      completer.completeError(StateError(message[2].toString()));
      return;
    }
    completer.complete(message[1] as Uint8List?);
  }

  void _handleWorkerError(dynamic error) {
    _commandPort = null;
    _failPending(StateError('Camera frame encoder isolate failed: $error'));
  }

  void _failPending(Object error) {
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      completer.completeError(error);
    }
  }

  Future<void> stop() async {
    final commandPort = _commandPort;
    _commandPort = null;
    commandPort?.send(null);
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;

    for (final completer in _pending.values) {
      completer.complete(null);
    }
    _pending.clear();

    await _responseSubscription?.cancel();
    await _errorSubscription?.cancel();
    _responseSubscription = null;
    _errorSubscription = null;
    _responses?.close();
    _errors?.close();
    _responses = null;
    _errors = null;
  }
}

class LiveStreamService {
  final ApiService _apiService = ApiService();
  WebSocket? _ws;
  http.Client? _httpClient;
  bool _running = false;
  bool _encoding = false;
  bool _httpInFlight = false;
  int _lastCaptureMs = 0;
  int _lastSentMs = 0;
  int _lastMetaMs = 0;
  int _lastWsRetryMs = 0;
  int _cameraFramesSeen = 0;
  int _framesEncoded = 0;
  int _framesWsQueued = 0;
  int _framesHttpAccepted = 0;
  int _serverFramesReceived = 0;
  double _serverVideoFps = 0;
  int _encodeFailures = 0;
  Timer? _watchdogTimer;
  final CameraFrameEncoder _frameEncoder = CameraFrameEncoder();
  GpsTelemetry _latestTelemetry = LocationService().currentTelemetry;
  String? _pendingDebugMessage;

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

  void _sendDebug(String msg) {
    try {
      if (_ws != null && _ws!.readyState == WebSocket.open) {
        _ws!.add(jsonEncode({'debug': msg}));
        _pendingDebugMessage = null;
      } else {
        _pendingDebugMessage = msg;
      }
    } catch (error) {
      _pendingDebugMessage = 'Unable to send stream diagnostics: $error';
    }
  }

  void _recordAck(
    Map<String, dynamic> data,
    void Function(Map<String, dynamic> ack) onAck,
  ) {
    final framesReceived = data['frames_received'];
    final videoFps = data['video_fps'] ?? data['fps'];
    if (framesReceived is num) {
      _serverFramesReceived = framesReceived.toInt();
    }
    if (videoFps is num) {
      _serverVideoFps = videoFps.toDouble();
    }
    onAck(data);
  }

  void _dispatchJpeg(
    String busId,
    Uint8List jpg,
    void Function(Map<String, dynamic> ack) onAck,
  ) {
    _lastSentMs = DateTime.now().millisecondsSinceEpoch;
    if (_ws != null && _ws!.readyState == WebSocket.open) {
      if (_lastSentMs - _lastMetaMs > 1200) {
        _lastMetaMs = _lastSentMs;
        _ws!.add(
          jsonEncode({
            'lat': _latestTelemetry.latitude,
            'lng': _latestTelemetry.longitude,
            'speed': _latestTelemetry.speedKmh,
          }),
        );
      }
      _ws!.add(jpg);
      _framesWsQueued++;
    } else {
      if (_lastSentMs - _lastWsRetryMs > 5000) {
        _lastWsRetryMs = _lastSentMs;
        unawaited(_connectWs(busId, onAck));
      }
      if (!_httpInFlight) {
        _httpInFlight = true;
        unawaited(_sendHttpRawFrame(busId, jpg, onAck));
      }
    }
  }

  Future<void> start({
    required CameraController controller,
    required String busId,
    required GpsTelemetry initialTelemetry,
    required void Function(Map<String, dynamic> ack) onAck,
    required FutureOr<void> Function(Object error) onError,
  }) async {
    if (_running) {
      throw StateError('A live camera stream is already running.');
    }
    if (!controller.value.isInitialized) {
      throw StateError('Camera controller is not initialized.');
    }
    if (controller.value.isStreamingImages) {
      throw StateError('Camera is already streaming images.');
    }

    _framesEncoded = 0;
    _cameraFramesSeen = 0;
    _framesWsQueued = 0;
    _framesHttpAccepted = 0;
    _serverFramesReceived = 0;
    _serverVideoFps = 0;
    _encodeFailures = 0;
    _pendingDebugMessage = null;
    _lastCaptureMs = 0;
    _lastSentMs = 0;
    _lastMetaMs = 0;
    _lastWsRetryMs = 0;
    _httpInFlight = false;
    _latestTelemetry = initialTelemetry;
    _httpClient ??= http.Client();
    try {
      await _frameEncoder.start();
    } catch (_) {
      await stop(controller);
      rethrow;
    }
    _running = true;

    try {
      await controller.startImageStream((CameraImage image) async {
        if (!_running) return;
        _cameraFramesSeen++;
        if (_encoding) return;

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - _lastCaptureMs < 33) return;
        _lastCaptureMs = nowMs;

        _encoding = true;
        try {
          final payload = RawFramePayload(
            width: image.width,
            height: image.height,
            planes: image.planes
                .map((plane) => Uint8List.fromList(plane.bytes))
                .toList(),
            bytesPerRow: image.planes.map((pl) => pl.bytesPerRow).toList(),
            bytesPerPixel: image.planes.map((pl) => pl.bytesPerPixel).toList(),
          );

          final Stopwatch? encodeTimer = _framesEncoded == 0
              ? (Stopwatch()..start())
              : null;
          final jpg = await _frameEncoder.encode(payload);
          if (_running && jpg != null) {
            if (_framesEncoded == 0) {
              _sendDebug(
                'yuv_stream active (${image.width}x${image.height}, '
                'planes=${image.planes.length}, jpg=${jpg.length}B, '
                'encode=${encodeTimer!.elapsedMilliseconds}ms)',
              );
            }
            _framesEncoded++;
            try {
              _dispatchJpeg(busId, jpg, onAck);
            } catch (error) {
              _sendDebug('Frame dispatch failed: $error');
            }
          } else if (_running && jpg == null) {
            _encodeFailures++;
            if (_encodeFailures == 1 || _encodeFailures % 30 == 0) {
              _sendDebug(
                'Camera frame encoder returned no JPEG '
                '($_encodeFailures failures)',
              );
            }
          }
        } catch (error) {
          _encodeFailures++;
          if (_encodeFailures == 1 || _encodeFailures % 30 == 0) {
            _sendDebug('Camera frame encoding failed: $error');
          }
        } finally {
          _encoding = false;
        }
      });
    } catch (e) {
      _sendDebug('Unable to start camera image stream: $e');
      await stop(controller);
      rethrow;
    }

    _lastWsRetryMs = DateTime.now().millisecondsSinceEpoch;
    unawaited(_connectWs(busId, onAck));

    var cameraFramesAtLastCheck = 0;
    var framesAtLastCheck = 0;
    var wsFramesAtLastCheck = 0;
    var httpFramesAtLastCheck = 0;
    var lastFrameCheckMs = DateTime.now().millisecondsSinceEpoch;
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_running) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final elapsedMs = now - lastFrameCheckMs;
      final cameraFps =
          (_cameraFramesSeen - cameraFramesAtLastCheck) * 1000 / elapsedMs;
      final framesSinceCheck = _framesEncoded - framesAtLastCheck;
      final outputFps = framesSinceCheck * 1000 / elapsedMs;
      final wsFps = (_framesWsQueued - wsFramesAtLastCheck) * 1000 / elapsedMs;
      final httpFps =
          (_framesHttpAccepted - httpFramesAtLastCheck) * 1000 / elapsedMs;
      _sendDebug(
        'Mobile FPS camera=${cameraFps.toStringAsFixed(1)} '
        'encoded=${outputFps.toStringAsFixed(1)} '
        'wsQueued=${wsFps.toStringAsFixed(1)} '
        'httpAccepted=${httpFps.toStringAsFixed(1)} '
        'server=${_serverVideoFps.toStringAsFixed(1)} '
        'serverFrames=$_serverFramesReceived',
      );
      if (_framesEncoded == framesAtLastCheck) {
        final reason = _cameraFramesSeen == cameraFramesAtLastCheck
            ? 'Camera image callbacks stopped.'
            : 'Camera frames arrive, but JPEG encoding stopped.';
        unawaited(_failStream(controller, onError, StateError(reason)));
      } else {
        cameraFramesAtLastCheck = _cameraFramesSeen;
        framesAtLastCheck = _framesEncoded;
        wsFramesAtLastCheck = _framesWsQueued;
        httpFramesAtLastCheck = _framesHttpAccepted;
        lastFrameCheckMs = now;
      }
    });
  }

  Future<void> _failStream(
    CameraController controller,
    FutureOr<void> Function(Object error) onError,
    Object error,
  ) async {
    if (!_running) return;
    _sendDebug('Stopping live stream: $error');
    await stop(controller);
    await onError(error);
  }

  Future<void> _sendHttpRawFrame(
    String busId,
    Uint8List jpg,
    void Function(Map<String, dynamic> ack) onAck,
  ) async {
    try {
      final client = _httpClient;
      if (client == null || !_running) return;
      final uri = Uri.parse(
        '${_apiService.serverUrl}/api/stream/raw_frame/${Uri.encodeComponent(busId)}'
        '?lat=${_latestTelemetry.latitude}&lng=${_latestTelemetry.longitude}&speed=${_latestTelemetry.speedKmh}',
      );
      final res = await client
          .post(uri, headers: {'Content-Type': 'image/jpeg'}, body: jpg)
          .timeout(const Duration(seconds: 3));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        _framesHttpAccepted++;
        _recordAck(data, onAck);
      } else {
        _pendingDebugMessage =
            'HTTP frame fallback returned status ${res.statusCode}';
      }
    } catch (error) {
      _pendingDebugMessage = 'HTTP frame fallback failed: $error';
    } finally {
      _httpInFlight = false;
    }
  }

  Future<void> _connectWs(
    String busId,
    void Function(Map<String, dynamic> ack) onAck,
  ) async {
    if (!_running) return;
    try {
      final url = _buildWsIngestUrl(busId);
      final ws = await WebSocket.connect(url)
          .timeout(const Duration(seconds: 4));
      if (!_running) {
        await ws.close();
        return;
      }
      _ws = ws;
      ws.add(
        jsonEncode({
          'lat': _latestTelemetry.latitude,
          'lng': _latestTelemetry.longitude,
          'speed': _latestTelemetry.speedKmh,
        }),
      );
      final pendingDebug = _pendingDebugMessage;
      if (pendingDebug != null) {
        _pendingDebugMessage = null;
        ws.add(jsonEncode({'debug': pendingDebug}));
      }
      ws.listen(
        (msg) {
          if (msg is String) {
            try {
              final data = jsonDecode(msg) as Map<String, dynamic>;
              _recordAck(data, onAck);
            } catch (_) {}
          }
        },
        onDone: () {
          if (_ws == ws) {
            _ws = null;
            _pendingDebugMessage = 'Ingest WebSocket closed by the server.';
          }
        },
        onError: (error) {
          if (_ws == ws) {
            _ws = null;
            _pendingDebugMessage = 'Ingest WebSocket error: $error';
          }
        },
      );
    } catch (error) {
      _ws = null;
      _pendingDebugMessage = 'Ingest WebSocket connection failed: $error';
    }
  }

  Future<void> stop(CameraController? controller) async {
    _running = false;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _pendingDebugMessage = null;
    _httpInFlight = false;
    try {
      if (controller != null &&
          controller.value.isInitialized &&
          controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
    await _frameEncoder.stop();
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    try {
      _httpClient?.close();
    } catch (_) {}
    _httpClient = null;
  }
}
