import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/api_service.dart';
import '../services/customer_report_analysis.dart';
import '../services/location_service.dart';
import '../theme/app_theme.dart';

class CustomerReportScreen extends StatefulWidget {
  const CustomerReportScreen({super.key, required this.currentTelemetry});

  final GpsTelemetry currentTelemetry;

  @override
  State<CustomerReportScreen> createState() => _CustomerReportScreenState();
}

class _CustomerReportScreenState extends State<CustomerReportScreen> {
  final ImagePicker _picker = ImagePicker();
  final ApiService _apiService = ApiService();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _commentsController = TextEditingController();
  final TextEditingController _latitudeController = TextEditingController();
  final TextEditingController _longitudeController = TextEditingController();

  LocalReportAnalysis? _analysis;
  String? _selectedName;
  String _progressMessage = 'Preparing server-side AI…';
  int _completedFrames = 0;
  int _totalFrames = 1;
  bool _isSelectingMedia = false;
  bool _isAnalyzing = false;
  bool _isSubmitting = false;
  bool _consentGiven = false;
  bool _analysisCancelled = false;

  @override
  void dispose() {
    _analysisCancelled = true;
    _nameController.dispose();
    _addressController.dispose();
    _commentsController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    super.dispose();
  }

  Future<void> _selectAndAnalyze() async {
    if (_isSelectingMedia || _isAnalyzing || _isSubmitting) return;
    setState(() {
      _analysis = null;
      _selectedName = null;
      _consentGiven = false;
      _isSelectingMedia = true;
      _progressMessage = 'Opening the media picker…';
      _completedFrames = 0;
      _totalFrames = 1;
    });

    try {
      final picked = await _picker.pickMedia();
      if (picked == null || !mounted) return;

      final isImage = _isImage(picked);
      if (!isImage && !_isVideo(picked)) {
        throw const FormatException('Choose a supported image or video file.');
      }

      setState(() {
        _selectedName = picked.name;
        _isSelectingMedia = false;
        _isAnalyzing = true;
        _analysisCancelled = false;
        _progressMessage = 'Uploading media for server-side YOLO analysis…';
        _completedFrames = 0;
        _totalFrames = 1;
      });

      setState(() => _progressMessage = 'Running the PC YOLO medium model…');
      final result = await _apiService.analyzeCustomerMedia(
        mediaBytes: await picked.readAsBytes(),
        filename: picked.name,
      );
      if (result['weights'] == null || result['confidence_threshold'] == null) {
        throw const FormatException(
          'The connected server is running an older customer-analysis API. '
          'Restart FastAPI from the updated MDC-Project folder, then try again.',
        );
      }
      final proofs = (result['proofs'] as List<dynamic>).map((item) {
        final proof = item as Map<String, dynamic>;
        return LocalReportProof(
          jpegBytes: base64Decode(proof['image_base64'] as String),
          frameSecond: (proof['frame_second'] as num).toDouble(),
          confidence: (proof['confidence'] as num).toDouble(),
        );
      }).toList(growable: false);
      final analysis = LocalReportAnalysis(
        framesAnalyzed: result['frames_analyzed'] as int,
        detectionCount: result['detection_count'] as int,
        maxConfidence: (result['max_confidence'] as num).toDouble(),
        proofs: proofs,
        modelVersion:
            '${result['model_version']} / ${result['weights']} @ conf ${result['confidence_threshold']}',
      );
      if (!mounted) return;
      setState(() => _analysis = analysis);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not analyze the selected media: $error'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSelectingMedia = false;
          _isAnalyzing = false;
        });
      }
    }
  }

  void _cancelAnalysis() {
    _analysisCancelled = true;
    setState(() => _progressMessage = 'Cancelling after the current frame…');
    unawaited(Navigator.of(context).maybePop());
  }

  bool _isImage(XFile file) {
    if (file.mimeType?.toLowerCase().startsWith('image/') == true) return true;
    final extension = file.name.split('.').last.toLowerCase();
    return const {'jpg', 'jpeg', 'png', 'webp', 'bmp'}.contains(extension);
  }

  bool _isVideo(XFile file) {
    if (file.mimeType?.toLowerCase().startsWith('video/') == true) return true;
    final extension = file.name.split('.').last.toLowerCase();
    return const {
      'mp4',
      'm4v',
      'mov',
      'avi',
      'mkv',
      'webm',
      '3gp',
    }.contains(extension);
  }

  void _useCurrentGps() {
    final telemetry = widget.currentTelemetry;
    if (!telemetry.isRealGps) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'A verified phone GPS fix is unavailable. Enter the capture coordinates manually.',
          ),
        ),
      );
      return;
    }
    _latitudeController.text = telemetry.latitude.toStringAsFixed(6);
    _longitudeController.text = telemetry.longitude.toStringAsFixed(6);
  }

  Future<void> _submitReport() async {
    final analysis = _analysis;
    final latitude = double.tryParse(_latitudeController.text.trim());
    final longitude = double.tryParse(_longitudeController.text.trim());
    final customerName = _nameController.text.trim();
    final address = _addressController.text.trim();

    if (analysis == null || analysis.proofs.isEmpty) {
      _showValidationError('Analyze an image or video with a pothole first.');
      return;
    }
    if (customerName.isEmpty || address.isEmpty) {
      _showValidationError('Enter your name and the road location/address.');
      return;
    }
    if (latitude == null ||
        longitude == null ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      _showValidationError('Enter valid latitude and longitude coordinates.');
      return;
    }
    if (!_consentGiven) {
      _showValidationError('Consent is required before sending this report.');
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      final metadata = <String, dynamic>{
        'customer_name': customerName,
        'address': address,
        'comments': _commentsController.text.trim(),
        'lat': latitude,
        'lng': longitude,
        'frames_analyzed': analysis.framesAnalyzed,
        'detection_count': analysis.detectionCount,
        'max_confidence': analysis.maxConfidence,
        'model_version': analysis.modelVersion,
        'proofs': analysis.proofs
            .map(
              (proof) => {
                'frame_second': proof.frameSecond,
                'confidence': proof.confidence,
              },
            )
            .toList(growable: false),
        'consent': true,
      };
      await _apiService.submitCustomerReport(
        metadata: metadata,
        proofImages: analysis.proofs
            .map((proof) => proof.jpegBytes)
            .toList(growable: false),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not submit customer report: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showValidationError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _discardReport() {
    _analysisCancelled = true;
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final analysis = _analysis;
    return Scaffold(
      appBar: AppBar(
        title: const Text('CUSTOMER REPORT'),
        actions: [
          if (analysis != null && !_isSubmitting)
            IconButton(
              tooltip: 'Discard local report',
              onPressed: _discardReport,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: SafeArea(
        child: _isAnalyzing || _isSelectingMedia
            ? _buildProgress()
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _buildIntro(),
                  const SizedBox(height: 16),
                  if (analysis == null)
                    _buildPicker()
                  else if (analysis.detectionCount == 0)
                    _buildNoDetections(analysis)
                  else
                    _buildReportForm(analysis),
                ],
              ),
      ),
    );
  }

  Widget _buildIntro() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text(
              'YOLO MEDIUM POTHOLE ANALYSIS',
              style: TextStyle(
                color: AppTheme.goldBright,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.6,
              ),
            ),
            SizedBox(height: 8),
            Text(
              'The selected media is analyzed by the PC environment YOLO medium model on the server. The server returns proof images for your review before submission.',
              style: TextStyle(color: AppTheme.textMuted, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPicker() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            const Icon(
              Icons.photo_library_outlined,
              size: 42,
              color: AppTheme.goldAccent,
            ),
            const SizedBox(height: 12),
            const Text(
              'Choose a road image or video',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            const Text(
              'Videos are sampled at evenly spaced timestamps, up to 40 frames.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _selectAndAnalyze,
              icon: const Icon(Icons.upload_file),
              label: const Text('SELECT IMAGE OR VIDEO'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgress() {
    final progress = _totalFrames == 0
        ? null
        : (_completedFrames / _totalFrames).clamp(0.0, 1.0);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: AppTheme.goldAccent),
            const SizedBox(height: 20),
            Text(
              _progressMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textLight, height: 1.5),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: progress,
              color: AppTheme.goldAccent,
              backgroundColor: AppTheme.cardDark,
            ),
            const SizedBox(height: 20),
            if (!_isSelectingMedia)
              TextButton(
                onPressed: _cancelAnalysis,
                child: const Text('CANCEL ANALYSIS'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoDetections(LocalReportAnalysis analysis) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            const Icon(
              Icons.check_circle_outline,
              color: AppTheme.successGreen,
              size: 40,
            ),
            const SizedBox(height: 10),
            const Text(
              'No potholes detected',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Weights: ${analysis.modelVersion}. The server checked ${analysis.framesAnalyzed} frame(s), but found no detections at that confidence threshold. Nothing was saved.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textMuted, height: 1.4),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _selectAndAnalyze,
              icon: const Icon(Icons.refresh),
              label: const Text('CHOOSE ANOTHER FILE'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReportForm(LocalReportAnalysis analysis) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _selectedName ?? 'Selected road media',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  '${analysis.detectionCount} detection(s) · '
                  '${analysis.framesAnalyzed} frame(s) analyzed · '
                  '${(analysis.maxConfidence * 100).toStringAsFixed(0)}% peak confidence',
                  style: const TextStyle(
                    color: AppTheme.goldBright,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 112,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: analysis.proofs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final proof = analysis.proofs[index];
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                          alignment: Alignment.bottomLeft,
                          children: [
                            Image.memory(
                              proof.jpegBytes,
                              width: 144,
                              height: 112,
                              fit: BoxFit.cover,
                            ),
                            Container(
                              width: 144,
                              padding: const EdgeInsets.all(5),
                              color: Colors.black87,
                              child: Text(
                                '${proof.frameSecond.toStringAsFixed(1)}s · '
                                '${(proof.confidence * 100).toStringAsFixed(0)}%',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _textField(
          controller: _nameController,
          label: 'Your name',
          maxLength: 120,
          textCapitalization: TextCapitalization.words,
        ),
        const SizedBox(height: 10),
        _textField(
          controller: _addressController,
          label: 'Road location / address',
          hint: 'Where was this image or video captured?',
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
        ),
        const SizedBox(height: 10),
        _textField(
          controller: _commentsController,
          label: 'Additional comments (optional)',
          maxLength: 3000,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'CAPTURE LOCATION',
                  style: TextStyle(
                    color: AppTheme.goldBright,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'The phone location is not assumed to be where older media was captured. Enter the capture coordinates or explicitly use the current GPS fix.',
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _textField(
                        controller: _latitudeController,
                        label: 'Latitude',
                        hint: 'e.g. 34.083700',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _textField(
                        controller: _longitudeController,
                        label: 'Longitude',
                        hint: 'e.g. 74.797300',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: widget.currentTelemetry.isRealGps
                      ? _useCurrentGps
                      : null,
                  icon: const Icon(Icons.my_location),
                  label: const Text('USE CURRENT PHONE GPS'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: CheckboxListTile(
            value: _consentGiven,
            onChanged: (value) =>
                setState(() => _consentGiven = value ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: AppTheme.goldAccent,
            title: const Text(
              'I consent to send this report',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            subtitle: const Text(
              'The selected media was uploaded for server-side analysis. With consent, report details and up to four proof JPEGs will be saved for supervisor review; the original upload is discarded after analysis.',
              style: TextStyle(color: AppTheme.textMuted, height: 1.35),
            ),
          ),
        ),
        const SizedBox(height: 14),
        ElevatedButton.icon(
          onPressed: _isSubmitting ? null : _submitReport,
          icon: _isSubmitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.primaryDark,
                  ),
                )
              : const Icon(Icons.send),
          label: Text(
            _isSubmitting ? 'SENDING REPORT…' : 'SEND CUSTOMER REPORT',
          ),
        ),
        TextButton(
          onPressed: _isSubmitting ? null : _discardReport,
          child: const Text('DECLINE AND DISCARD LOCAL REPORT'),
        ),
      ],
    );
  }

  Widget _textField({
    required TextEditingController controller,
    required String label,
    String? hint,
    int? maxLength,
    int maxLines = 1,
    TextCapitalization textCapitalization = TextCapitalization.none,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      maxLength: maxLength,
      maxLines: maxLines,
      textCapitalization: textCapitalization,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
        filled: true,
        fillColor: AppTheme.surfaceDark,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}
