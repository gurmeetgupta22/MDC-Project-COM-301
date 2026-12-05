import 'package:flutter/material.dart';
import 'theme/app_theme.dart';
import 'screens/home_stream_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NagarDristhiMobileApp());
}

class NagarDristhiMobileApp extends StatelessWidget {
  const NagarDristhiMobileApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NagarDristhi Mobile AI Hub',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: const HomeStreamScreen(),
    );
  }
}
