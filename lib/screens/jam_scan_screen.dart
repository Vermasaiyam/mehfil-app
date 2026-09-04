import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme.dart';

/// A full-screen camera scanner for joining a jam from inside the app. Pops with
/// the FIRST decoded string — a `?jam=` link or a bare code — which the caller
/// parses (jamFromUrl / readJamCode) and joins. Pops null on cancel. The CAMERA
/// permission is requested by mobile_scanner the first time this opens.
class JamScanScreen extends StatefulWidget {
  const JamScanScreen({super.key});

  static Future<String?> open(BuildContext context) => Navigator.of(context)
      .push<String>(MaterialPageRoute(builder: (_) => const JamScanScreen()));

  @override
  State<JamScanScreen> createState() => _JamScanScreenState();
}

class _JamScanScreenState extends State<JamScanScreen> {
  final MobileScannerController _controller = MobileScannerController();
  bool _handled = false; // pop once — the camera fires many frames

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw != null && raw.isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(raw);
        return;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Cream.c50),
        title: const Text('Scan a jam QR',
            style: TextStyle(color: Cream.c50, fontSize: 16)),
      ),
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(controller: _controller, onDetect: _onDetect),
            // A simple framing square, so it's clear where to aim.
            Center(
              child: Container(
                width: 240,
                height: 240,
                decoration: BoxDecoration(
                  border: Border.all(color: Gold.c400, width: 3),
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 40,
              child: Center(
                child: Text('Point at a Mehfil jam QR',
                    style: TextStyle(color: Colors.white70, fontSize: 13)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
