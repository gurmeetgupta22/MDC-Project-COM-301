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
  late TextEditingController _mediaMtxController;
  late TextEditingController _rtspPortController;
  late TextEditingController _webrtcPortController;

  String? _pingResult;
  bool _isTesting = false;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(text: _api.serverUrl);
    _mediaMtxController = TextEditingController(text: _api.mediaMtxHost);
    _rtspPortController = TextEditingController(text: _api.rtspPort.toString());
    _webrtcPortController = TextEditingController(text: _api.webrtcPort.toString());
  }

  @override
  void dispose() {
    _serverController.dispose();
    _mediaMtxController.dispose();
    _rtspPortController.dispose();
    _webrtcPortController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _pingResult = null;
    });

    _api.serverUrl = _serverController.text.trim();
    _api.mediaMtxHost = _mediaMtxController.text.trim();
    _api.rtspPort = int.tryParse(_rtspPortController.text.trim()) ?? 8554;
    _api.webrtcPort = int.tryParse(_webrtcPortController.text.trim()) ?? 8889;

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
    _api.mediaMtxHost = _mediaMtxController.text.trim();
    _api.rtspPort = int.tryParse(_rtspPortController.text.trim()) ?? 8554;
    _api.webrtcPort = int.tryParse(_webrtcPortController.text.trim()) ?? 8889;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved successfully.')),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('EDGE HUB & MOBILE NETWORK SETTINGS'),
      ),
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
                      'PUBLIC TUNNEL (4G/5G MOBILE DATA) OR LOCAL URL',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.goldAccent,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'No same Wi-Fi needed: run ./start_public_hub.sh on your PC and paste the https://... tunnel URL below to stream over 4G/5G mobile data.',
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
                        hintText: 'https://xxxx.lhr.life or https://xxxx.trycloudflare.com',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      onPressed: _isTesting ? null : _testConnection,
                      icon: const Icon(Icons.network_check, size: 16),
                      label: Text(_isTesting ? 'PINGING HUB...' : 'TEST HUB CONNECTION'),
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
                      'MEDIAMTX RTSP & WEBRTC PROXY (OPTIONAL)',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.goldAccent,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _mediaMtxController,
                      decoration: const InputDecoration(
                        labelText: 'MediaMTX Host / IP',
                        hintText: 'localhost',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _rtspPortController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'RTSP Port',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _webrtcPortController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'WebRTC (WHEP) Port',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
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
