import 'package:flutter/material.dart';

import 'dev/loopback_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TetherApp());
}

class TetherApp extends StatelessWidget {
  const TetherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tether',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF6C8CFF),
      ),
      // Phase 0: developer loopback screen. Later phases route to the 3D
      // onboarding on first run, then Host tray UI / Remote Agent Dashboard.
      home: const LoopbackPage(),
    );
  }
}
