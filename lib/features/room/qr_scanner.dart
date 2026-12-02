import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app/theme.dart';
import '../../game/join_link.dart';

/// Scans the host's lobby QR and returns the room code (R2).
/// Shows a plain message instead of a camera if there's no camera access.
Future<String?> scanRoomCode(BuildContext context) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CY.bg,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => const _ScannerSheet(),
    );

class _ScannerSheet extends StatefulWidget {
  const _ScannerSheet();

  @override
  State<_ScannerSheet> createState() => _ScannerSheetState();
}

class _ScannerSheetState extends State<_ScannerSheet> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;

  /// Something was scanned, but it wasn't a Caught Ya! code.
  bool _wrongCode = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final code = b.rawValue == null ? null : codeFromScan(b.rawValue!);
      if (code != null) {
        _done = true;
        Navigator.pop(context, code);
        return;
      }
    }
    if (!_wrongCode) setState(() => _wrongCode = true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Scan the host’s QR', style: t.titleLarge),
            Text('It’s on the host’s lobby screen.',
                style: t.bodyMedium?.copyWith(color: CY.inkSoft)),
            const SizedBox(height: 12),
            AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: ColoredBox(
                  color: CY.ink,
                  child: MobileScanner(
                    controller: _controller,
                    onDetect: _onDetect,
                    errorBuilder: (_, error) => _NoCamera(error: error),
                    overlayBuilder: (_, _) => const _Frame(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _wrongCode
                  ? 'That QR isn’t a Caught Ya! room. Try the one on the host’s lobby.'
                  : 'Point your camera at the code.',
              style: t.bodyMedium?.copyWith(color: _wrongCode ? CY.red : CY.inkSoft),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Type the code instead'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame();

  @override
  Widget build(BuildContext context) => Center(
        child: FractionallySizedBox(
          widthFactor: 0.65,
          heightFactor: 0.65,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: CY.card, width: 4),
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
      );
}

class _NoCamera extends StatelessWidget {
  const _NoCamera({required this.error});
  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          denied
              ? 'Camera access is off.\nAllow it in settings, or type the code.'
              : 'No camera here.\nType the code instead.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(color: CY.card),
        ),
      ),
    );
  }
}
