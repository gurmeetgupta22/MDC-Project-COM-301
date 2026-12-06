import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nagardristhi_mobile/main.dart';
import 'package:nagardristhi_mobile/services/location_service.dart';
import 'package:nagardristhi_mobile/services/live_stream_service.dart';

void main() {
  testWidgets('NagarDristhi Mobile smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const NagarDristhiMobileApp());
    expect(find.text('NAGARDRISTHI'), findsOneWidget);
    expect(find.text('START LIVE STREAM'), findsOneWidget);
    expect(find.text('UPLOAD A VIDEO OR IMAGE'), findsOneWidget);
    expect(find.text('RECORD VIDEO WITH GEOTAG & SEND TO MODEL'), findsNothing);
    LocationService().stopTracking();
    await tester.pumpAndSettle();
  });

  test('camera frames encode to JPEG on the background isolate', () async {
    const w = 320;
    const h = 240;
    final y = Uint8List.fromList(List.filled(w * h, 128));
    final u = Uint8List.fromList(List.filled((w ~/ 2) * (h ~/ 2), 128));
    final v = Uint8List.fromList(List.filled((w ~/ 2) * (h ~/ 2), 128));

    final jpg3 = encodeCameraFrameToJpeg(
      RawFramePayload(
        width: w,
        height: h,
        planes: [y, u, v],
        bytesPerRow: [w, w ~/ 2, w ~/ 2],
        bytesPerPixel: [1, 1, 1],
      ),
    );
    expect(jpg3, isNotNull);
    expect(jpg3![0], equals(0xFF));
    expect(jpg3[1], equals(0xD8));
    expect(img.decodeJpg(jpg3)!.width, equals(w));

    final encoder = CameraFrameEncoder();
    await encoder.start();
    try {
      final payload = RawFramePayload(
        width: w,
        height: h,
        planes: [y, u, v],
        bytesPerRow: [w, w ~/ 2, w ~/ 2],
        bytesPerPixel: [1, 1, 1],
      );
      final backgroundJpg = await encoder.encode(payload);
      expect(backgroundJpg, isNotNull);
      expect(backgroundJpg![0], equals(0xFF));
      expect(backgroundJpg[1], equals(0xD8));
      expect(await encoder.encode(payload), isNotNull);
    } finally {
      await encoder.stop();
    }

    final uv = Uint8List.fromList(List.filled(w * (h ~/ 2), 128));
    final jpg2 = encodeCameraFrameToJpeg(
      RawFramePayload(
        width: w,
        height: h,
        planes: [y, uv],
        bytesPerRow: [w, w],
        bytesPerPixel: [1, 2],
      ),
    );
    expect(jpg2, isNotNull);
    expect(jpg2![0], equals(0xFF));
    expect(jpg2[1], equals(0xD8));
  });

  test('large camera frames resize to the configured 320px width', () {
    const w = 720;
    const h = 480;
    final y = Uint8List.fromList(List.filled(w * h, 128));
    final u = Uint8List.fromList(List.filled((w ~/ 2) * (h ~/ 2), 128));
    final v = Uint8List.fromList(List.filled((w ~/ 2) * (h ~/ 2), 128));

    final jpg = encodeCameraFrameToJpeg(
      RawFramePayload(
        width: w,
        height: h,
        planes: [y, u, v],
        bytesPerRow: [w, w ~/ 2, w ~/ 2],
        bytesPerPixel: [1, 1, 1],
      ),
    );

    expect(jpg, isNotNull);
    final decoded = img.decodeJpg(jpg!)!;
    expect(decoded.width, equals(320));
    expect(decoded.height, equals(213));
  });

  test('camera JPEG encoding surfaces malformed frame metadata', () {
    expect(
      () => encodeCameraFrameToJpeg(
        RawFramePayload(
          width: 2,
          height: 2,
          planes: [Uint8List(4)],
          bytesPerRow: [],
          bytesPerPixel: [],
        ),
      ),
      throwsA(isA<RangeError>()),
    );
  });
}
