import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../ui/tether_style.dart';

/// A parsed `tether://pair` QR payload.
class PairPayload {
  const PairPayload({required this.hostId, this.signalingUrl});

  final String hostId;
  final String? signalingUrl;

  /// Accepts `tether://pair?v=1&id=THR-XXXX-XXXX&s=<url-encoded ws url>`.
  /// Also accepts the web link form the host shows since 0.24.9,
  /// `https://hostpocket-app.vercel.app/?src=qr&pair=THR-…` (a phone camera
  /// opens it straight into the web app), and a bare device ID.
  static PairPayload? parse(String raw) {
    final text = raw.trim();
    final uri = Uri.tryParse(text);
    if (uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        (uri.queryParameters['pair'] ?? '').isNotEmpty) {
      return PairPayload(
        hostId: uri.queryParameters['pair']!.toUpperCase(),
        signalingUrl: uri.queryParameters['s'],
      );
    }
    if (uri != null && uri.scheme == 'tether' && uri.host == 'pair') {
      final id = uri.queryParameters['id'];
      if (id == null || id.isEmpty) return null;
      return PairPayload(
        hostId: id.toUpperCase(),
        signalingUrl: uri.queryParameters['s'],
      );
    }
    // Bare ID fallback: looks like THR-XXXX-XXXX.
    if (RegExp(r'^[A-Za-z0-9]{2,4}(-[A-Za-z0-9]{3,6}){1,3}$').hasMatch(text)) {
      return PairPayload(hostId: text.toUpperCase());
    }
    return null;
  }
}

/// Full-screen camera scanner for the host's pairing QR.
/// Pops with a [PairPayload] on success.
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  bool _done = false; // debounce: detector fires many times per second

  // Explicit controller so detection is reliable in the browser (zxing) as well
  // as native: QR-only + no duplicate spam, auto-started.
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final payload = PairPayload.parse(barcode.rawValue ?? '');
      if (payload != null) {
        _done = true;
        Navigator.of(context).pop(payload);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('SCAN PAIRING CODE', style: T.label),
        centerTitle: false,
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.no_photography_rounded,
                        color: Colors.white54, size: 40),
                    const SizedBox(height: 16),
                    Text(
                      'Camera unavailable. Allow camera access in your browser, '
                      'or go back and type the Computer ID.',
                      textAlign: TextAlign.center,
                      style: T.body.copyWith(color: Colors.white70),
                    ),
                    const SizedBox(height: 20),
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('Type it instead'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Viewfinder frame.
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: T.signal, width: 2),
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
          Positioned(
            bottom: 48,
            left: 0,
            right: 0,
            child: Text(
              'Point at the QR code on your computer\n(Hostpocket → Pair a phone → QR)',
              textAlign: TextAlign.center,
              style: T.body.copyWith(color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }
}
