import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  // Configurable Edge Server URL (supports Public HTTPS Tunnel for 4G/5G or Local Wi-Fi)
  String _serverUrl = 'http://localhost:8000';
  String get serverUrl => _serverUrl;
  set serverUrl(String value) {
    var v = value.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    _serverUrl = v.isEmpty ? 'http://localhost:8000' : v;
  }

  String getMediaMtxWebRtcUrl(String busId) {
    final path = _mediaPath(busId);
    return '$serverUrl/api/mediamtx/live/$path/whep';
  }

  String getMediaMtxWhipUrl(String busId) {
    final path = _mediaPath(busId);
    return '$serverUrl/api/mediamtx/live/$path/whip';
  }

  String _mediaPath(String busId) {
    return busId.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '');
  }

  Future<bool> checkHealth() async {
    try {
      final res = await http
          .get(Uri.parse('$serverUrl/health'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data['status'] == 'ok';
      }
    } catch (_) {}
    return false;
  }

  Future<Map<String, dynamic>> registerMediaMtxStream({
    required String busId,
    required double lat,
    required double lng,
    required double speed,
    String? customStreamUrl,
  }) async {
    final url = '$serverUrl/api/stream/register';
    final res = await http.post(
      Uri.parse(url),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'bus_id': busId,
        'stream_url': customStreamUrl ?? getMediaMtxWebRtcUrl(busId),
        'stream_type': 'mediamtx_whip',
        'lat': lat,
        'lng': lng,
        'speed': speed,
        'heading': 110.0,
        'device_label': 'NagarDristhi Mobile Dashcam',
      }),
    );
    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>?> getStreamTelemetry(String busId) async {
    try {
      final response = await http
          .get(
            Uri.parse(
              '$serverUrl/api/stream/telemetry/${Uri.encodeComponent(busId)}',
            ),
          )
          .timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return null;
      return jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> sendHeartbeat({
    required String busId,
    required double lat,
    required double lng,
    required double speed,
  }) async {
    final url =
        '$serverUrl/api/stream/heartbeat/$busId?lat=$lat&lng=$lng&speed=$speed';
    try {
      await http.post(Uri.parse(url));
    } catch (_) {}
  }

  Future<void> unregisterStream(String busId) async {
    final url = '$serverUrl/api/stream/$busId';
    try {
      await http.delete(Uri.parse(url));
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> pushLiveFrame({
    required String busId,
    required Uint8List jpegBytes,
    required double lat,
    required double lng,
    required double speed,
  }) async {
    final uri = Uri.parse(
      '$serverUrl/api/stream/frame/${Uri.encodeComponent(busId)}',
    );
    final request = http.MultipartRequest('POST', uri);
    request.fields['lat'] = lat.toString();
    request.fields['lng'] = lng.toString();
    request.fields['speed'] = speed.toString();
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        jpegBytes,
        filename: 'frame.jpg',
        contentType: MediaType('image', 'jpeg'),
      ),
    );
    try {
      final streamedRes = await request.send().timeout(
        const Duration(seconds: 4),
      );
      final res = await http.Response.fromStream(streamedRes);
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>> submitCustomerReport({
    required Map<String, dynamic> metadata,
    required List<Uint8List> proofImages,
  }) async {
    if (metadata['consent'] != true) {
      throw ArgumentError('Explicit consent is required to send a report.');
    }
    if (proofImages.isEmpty || proofImages.length > 4) {
      throw ArgumentError('A report must include between one and four proofs.');
    }

    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$serverUrl/api/customer-reports'),
    );
    request.fields['report_json'] = jsonEncode(metadata);
    for (var index = 0; index < proofImages.length; index++) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'proof_files',
          proofImages[index],
          filename: 'customer_proof_${index + 1}.jpg',
          contentType: MediaType('image', 'jpeg'),
        ),
      );
    }
    final client = http.Client();
    try {
      final streamedResponse = await client
          .send(request)
          .timeout(const Duration(seconds: 90));
      final response = await http.Response.fromStream(streamedResponse);
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 201) {
        throw Exception(
          body['detail']?.toString() ??
              'Report submission failed (${response.statusCode}).',
        );
      }
      final report = body['report'];
      if (report is! Map<String, dynamic>) {
        throw const FormatException(
          'The server accepted the report without returning its record.',
        );
      }
      return report;
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> analyzeCustomerMedia({
    required Uint8List mediaBytes,
    required String filename,
  }) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$serverUrl/api/customer-reports/analyze'),
    )..files.add(http.MultipartFile.fromBytes('file', mediaBytes, filename: filename));
    final client = http.Client();
    try {
      final streamed = await client.send(request).timeout(const Duration(minutes: 5));
      final response = await http.Response.fromStream(streamed);
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw Exception(body['detail']?.toString() ?? 'Media analysis failed.');
      }
      return body;
    } finally {
      client.close();
    }
  }

  Future<List<dynamic>> fetchComplaints() async {
    final res = await http.get(Uri.parse('$serverUrl/api/complaints'));
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      return data['complaints'] ?? [];
    }
    return [];
  }
}
