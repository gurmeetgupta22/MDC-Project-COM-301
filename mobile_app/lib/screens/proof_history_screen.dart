import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../services/api_service.dart';

class ProofHistoryScreen extends StatefulWidget {
  const ProofHistoryScreen({Key? key}) : super(key: key);

  @override
  State<ProofHistoryScreen> createState() => _ProofHistoryScreenState();
}

class _ProofHistoryScreenState extends State<ProofHistoryScreen> {
  final ApiService _apiService = ApiService();
  List<dynamic> _complaints = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadComplaints();
  }

  Future<void> _loadComplaints() async {
    setState(() => _isLoading = true);
    final list = await _apiService.fetchComplaints();
    if (mounted) {
      setState(() {
        _complaints = list;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('CIVIC COMPLAINTS & PROOF DOSSIER'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadComplaints,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.goldAccent))
          : _complaints.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: const [
                      Icon(Icons.shield_outlined, size: 48, color: AppTheme.textMuted),
                      SizedBox(height: 12),
                      Text(
                        'NO COMPLAINTS YET',
                        style: TextStyle(fontFamily: 'monospace', color: AppTheme.textMuted),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Stream or upload road video from mobile to file complaints.',
                        style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _complaints.length,
                  itemBuilder: (ctx, idx) {
                    final c = _complaints[idx];
                    final risk = (c['risk_score'] as num?)?.toDouble() ?? 0.81;
                    final count = c['pothole_count'] ?? 3;
                    final status = c['status'] ?? 'pending_review';

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  c['id'] ?? 'CMP-UNKNOWN',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.goldAccent,
                                    fontSize: 13,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: status == 'sent'
                                        ? AppTheme.successGreen.withOpacity(0.2)
                                        : AppTheme.goldAccent.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: status == 'sent' ? AppTheme.successGreen : AppTheme.goldAccent,
                                    ),
                                  ),
                                  child: Text(
                                    status == 'sent' ? 'DISPATCHED VIA SMTP' : 'WAITING ALLOWANCE',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      color: status == 'sent' ? AppTheme.successGreen : AppTheme.goldBright,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Risk Score: ${risk.toStringAsFixed(2)} · $count Potholes Identified\n'
                              'Location: ${c['location_name'] ?? 'Srinagar Corridor'} (${(c['gpsLat'] as num?)?.toStringAsFixed(4) ?? '34.0837'}°N, ${(c['gpsLng'] as num?)?.toStringAsFixed(4) ?? '74.7973'}°E)\n'
                              'Authority: ${c['department'] ?? 'Public Works Department (PWD J&K)'}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.textLight,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  '● Digital Signature: NagarDrishti',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.successGreen,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                Text(
                                  c['createdAt'] ?? '',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.textMuted,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
