import 'dart:typed_data';

class LocalReportProof {
  const LocalReportProof({
    required this.jpegBytes,
    required this.frameSecond,
    required this.confidence,
  });

  final Uint8List jpegBytes;
  final double frameSecond;
  final double confidence;
}

class LocalReportAnalysis {
  const LocalReportAnalysis({
    required this.framesAnalyzed,
    required this.detectionCount,
    required this.maxConfidence,
    required this.proofs,
    required this.modelVersion,
  });

  final int framesAnalyzed;
  final int detectionCount;
  final double maxConfidence;
  final List<LocalReportProof> proofs;
  final String modelVersion;
}
