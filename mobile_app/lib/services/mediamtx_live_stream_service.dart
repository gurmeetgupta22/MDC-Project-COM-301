import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

import 'api_service.dart';

class MediaMtxLiveStreamService {
  final ApiService _apiService = ApiService();
  final http.Client _httpClient = http.Client();

  MediaStream? _cameraStream;
  RTCPeerConnection? _peerConnection;
  Uri? _whipSessionUri;
  bool _publishing = false;

  Future<MediaStream> initializeCamera() async {
    final existing = _cameraStream;
    if (existing != null) return existing;

    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': false,
      'video': {
        'facingMode': 'environment',
        'width': {'ideal': 640},
        'height': {'ideal': 480},
        'frameRate': {'ideal': 30, 'max': 30},
      },
    });
    _cameraStream = stream;
    return stream;
  }

  Future<void> start({
    required String busId,
    required void Function(String state) onConnectionState,
  }) async {
    if (_publishing) {
      throw StateError('A MediaMTX live stream is already publishing.');
    }

    final stream = _cameraStream;
    if (stream == null || stream.getVideoTracks().isEmpty) {
      throw StateError('The mobile camera is not initialized.');
    }

    _publishing = true;
    final whipUrl = Uri.parse(_apiService.getMediaMtxWhipUrl(busId));
    final connected = Completer<void>();

    try {
      final peer = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
        'sdpSemantics': 'unified-plan',
      });
      _peerConnection = peer;
      peer.onConnectionState = (state) {
        onConnectionState(state.name);
      };
      peer.onIceConnectionState = (state) {
        if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
            state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
          if (!connected.isCompleted) connected.complete();
        } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
          if (!connected.isCompleted) {
            connected.completeError(
              StateError('ICE could not reach the MediaMTX media ports.'),
            );
          }
        }
      };

      for (final track in stream.getVideoTracks()) {
        await peer.addTrack(track, stream);
      }
      final h264Codecs =
          (await getRtpSenderCapabilities('video')).codecs
              ?.where((codec) => codec.mimeType.toLowerCase() == 'video/h264')
              .toList() ??
          [];
      if (h264Codecs.isEmpty) {
        throw StateError(
          'This device does not provide an H.264 WebRTC encoder.',
        );
      }
      final transceivers = await peer.getTransceivers();
      for (final transceiver in transceivers) {
        if (transceiver.sender.track?.kind == 'video') {
          await transceiver.setCodecPreferences(h264Codecs);
        }
      }

      final offer = await peer.createOffer({
        'offerToReceiveAudio': false,
        'offerToReceiveVideo': false,
      });
      final gatheringComplete = Completer<void>();
      peer.onIceGatheringState = (state) {
        if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
            !gatheringComplete.isCompleted) {
          gatheringComplete.complete();
        }
      };
      await peer.setLocalDescription(offer);
      if (peer.iceGatheringState !=
          RTCIceGatheringState.RTCIceGatheringStateComplete) {
        try {
          await gatheringComplete.future.timeout(const Duration(seconds: 12));
        } on TimeoutException {
          final partialDescription = await peer.getLocalDescription();
          if (partialDescription?.sdp?.contains('a=candidate:') != true) {
            throw StateError(
              'ICE gathering timed out without producing any candidates.',
            );
          }
          debugPrint(
            'ICE gathering timed out; continuing with candidates gathered so far.',
          );
        }
      }

      final localDescription = await peer.getLocalDescription();
      if (localDescription?.sdp == null) {
        throw StateError('WebRTC did not produce a local SDP offer.');
      }
      final response = await _httpClient
          .post(
            whipUrl,
            headers: const {'Content-Type': 'application/sdp'},
            body: localDescription!.sdp,
          )
          .timeout(
            const Duration(seconds: 12),
            onTimeout: () => throw TimeoutException(
              'WHIP signaling request timed out. Check the Server URL and backend.',
            ),
          );
      if (response.statusCode != 201 && response.statusCode != 200) {
        throw StateError(
          'MediaMTX WHIP publish failed (${response.statusCode}): '
          '${response.body}',
        );
      }

      final location = response.headers['location'];
      if (location == null || location.isEmpty) {
        throw StateError('MediaMTX WHIP response omitted its session URL.');
      }
      _whipSessionUri = whipUrl.resolve(location);
      await peer.setRemoteDescription(
        RTCSessionDescription(response.body, 'answer'),
      );
      await connected.future.timeout(const Duration(seconds: 20));
      onConnectionState('connected');
    } catch (error) {
      await stop();
      rethrow;
    }
  }

  Future<void> stop() async {
    _publishing = false;
    final sessionUri = _whipSessionUri;
    _whipSessionUri = null;
    if (sessionUri != null) {
      try {
        final response = await _httpClient
            .delete(sessionUri)
            .timeout(const Duration(seconds: 5));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          debugPrint(
            'MediaMTX WHIP session cleanup returned ${response.statusCode}.',
          );
        }
      } catch (error) {
        debugPrint('MediaMTX WHIP session cleanup failed: $error');
      }
    }
    final peer = _peerConnection;
    _peerConnection = null;
    if (peer != null) {
      await peer.close();
      await peer.dispose();
    }
  }

  Future<void> dispose() async {
    await stop();
    final stream = _cameraStream;
    _cameraStream = null;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        await track.stop();
      }
      await stream.dispose();
    }
    _httpClient.close();
  }
}
