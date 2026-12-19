import 'package:flutter/material.dart';

import 'loopback.dart';

// After running `flutter_rust_bridge_codegen generate` (see app/README.md),
// uncomment the two BRIDGE lines below to show "hello from Rust" on screen.
// import '../bridge/generated/api.dart' as rust; // BRIDGE

/// Phase 0 developer screen: prove the pipe.
///
/// Runs the two-peer data-channel loopback through the signaling server and
/// reports the echo + round-trip time. Replaced by the real onboarding +
/// Agent Dashboard in later phases.
class LoopbackPage extends StatefulWidget {
  const LoopbackPage({super.key});

  @override
  State<LoopbackPage> createState() => _LoopbackPageState();
}

class _LoopbackPageState extends State<LoopbackPage> {
  final _serverController = TextEditingController(
    text: const String.fromEnvironment(
      'TETHER_SIGNALING',
      defaultValue: 'ws://127.0.0.1:8787',
    ),
  );

  String? _status;
  bool _running = false;

  Future<void> _run() async {
    setState(() {
      _running = true;
      _status = 'Connecting two peers through the signaling server…';
    });
    try {
      final result =
          await runDataChannelLoopback(Uri.parse(_serverController.text));
      const rustHello = 'bridge not generated yet (see app/README.md)';
      // final rustHello = rust.helloFromRust(); // BRIDGE
      setState(() {
        _status = '✅ P2P data channel works!\n'
            'Echo: "${result.echo}"\n'
            'Round trip: ${result.roundTrip.inMicroseconds / 1000} ms\n'
            'Rust: $rustHello';
      });
    } catch (e) {
      setState(() => _status = '❌ Loopback failed: $e');
    } finally {
      setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Hostpocket — Phase 0: prove the pipe')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _serverController,
              decoration: const InputDecoration(
                labelText: 'Signaling server',
                helperText: 'cargo run -p tether-signaling  (listens on :8787)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _running ? null : _run,
              icon: const Icon(Icons.cable),
              label: Text(_running ? 'Running…' : 'Run data-channel loopback'),
            ),
            const SizedBox(height: 24),
            if (_status != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(
                    _status!,
                    style: const TextStyle(fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace']),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _serverController.dispose();
    super.dispose();
  }
}
