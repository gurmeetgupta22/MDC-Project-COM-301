import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../services/api_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({Key? key}) : super(key: key);

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final ApiService _api = ApiService();
  late TextEditingController _serverController;

  String? _pingResult;
  bool _isTesting = false;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(text: _api.serverUrl);
  }

  @override
  void dispose() {
    _serverController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _pingResult = null;
    });

    _api.serverUrl = _serverController.text.trim();

    final ok = await _api.checkHealth();
    setState(() {
      _isTesting = false;
      _pingResult = ok
          ? 'Connected: NagarDristhi Edge-AI Hub reachable at ${_api.serverUrl}'
          : 'Failed to reach ${_api.serverUrl}. Check your tunnel URL or backend status.';
    });
  }

  void _saveSettings() {
    _api.serverUrl = _serverController.text.trim();

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved successfully.')),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('EDGE HUB & MOBILE NETWORK SETTINGS')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'API & WHIP/WHEP SIGNALING URL',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.goldAccent,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Use the FastAPI URL for dashboard, WHIP/WHEP signaling, and telemetry. A tunnel can carry signaling; the encoded video uses direct WebRTC media ports.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.textMuted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _serverController,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Server / Public Tunnel URL',
                        hintText: 'https://your-public-api-host',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      onPressed: _isTesting ? null : _testConnection,
                      icon: const Icon(Icons.network_check, size: 16),
                      label: Text(
                        _isTesting ? 'PINGING HUB...' : 'TEST HUB CONNECTION',
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.surfaceDark,
                        foregroundColor: AppTheme.goldAccent,
                        side: const BorderSide(color: AppTheme.goldAccent),
                      ),
                    ),
                    if (_pingResult != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _pingResult!,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          color: _pingResult!.startsWith('Connected')
                              ? AppTheme.successGreen
                              : AppTheme.criticalRed,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'DIRECT WEBRTC MEDIA NETWORK',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.goldAccent,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'On the server, set MEDIAMTX_PUBLIC_HOST to its public IP/DNS name and allow inbound UDP 8189 (TCP 8189 is the fallback). The dashboard and phone send signaling through the Server URL above; video packets go directly to that public host.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.textMuted,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: _saveSettings,
              child: const Text('SAVE SETTINGS'),
            ),
          ],
        ),
      ),
    );
  }
}
