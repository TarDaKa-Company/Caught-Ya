import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../media/face_hint.dart';
import '../../app/test_mode.dart';

/// In-app camera viewfinder (no gallery uploads). Falls back to a
/// placeholder when no camera is available (desktop, simulator, denied
/// permission) so the flow can still be tested; the Figma "16 · Camera
/// denied" state goes here.
class SnapCamera extends StatefulWidget {
  const SnapCamera({
    super.key,
    required this.onShot,
    this.enabled = true,
    this.front = false,
  });

  /// Called with the captured JPEG bytes (null in placeholder mode) and
  /// whether the face hint found no face (R22). `noFace` is false when the
  /// check can't run on this platform.
  final void Function(Uint8List? bytes, bool noFace) onShot;
  final bool enabled;

  /// Selfie camera.
  final bool front;

  @override
  State<SnapCamera> createState() => _SnapCameraState();
}

class _SnapCameraState extends State<SnapCamera> {
  CameraController? _controller;
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw CameraException('none', 'No camera');
      final want = widget.front
          ? CameraLensDirection.front
          : CameraLensDirection.back;
      final back = cams.firstWhere(
        (c) => c.lensDirection == want,
        orElse: () => cams.first,
      );
      // ~1280px long side, matching the PRD's upload size.
      final c = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await c.initialize();
      if (!mounted) return c.dispose();
      setState(() => _controller = c);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _shoot() async {
    if (_busy || !widget.enabled) return;
    setState(() => _busy = true);
    try {
      final c = _controller;
      if (c != null && c.value.isInitialized) {
        final file = await c.takePicture();
        final face = kIsWeb ? null : await hasFace(file.path);
        widget.onShot(await file.readAsBytes(), face == false);
      } else {
        widget.onShot(null, false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return ClipRRect(
      borderRadius: BorderRadius.circular(CY.radius),
      child: Container(
        decoration: BoxDecoration(
          color: CY.ink,
          borderRadius: BorderRadius.circular(CY.radius),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (c != null && c.value.isInitialized)
              FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: c.value.previewSize?.height ?? 1,
                  height: c.value.previewSize?.width ?? 1,
                  child: CameraPreview(c),
                ),
              )
            else
              Center(
                child: Text(
                  !_failed
                      ? 'Starting camera…'
                      : testMode
                      ? 'No camera here,\nshutter uses a test photo'
                      : 'Camera is off.\nAllow camera access to play.',
                  textAlign: TextAlign.center,
                  style: scribble(22).copyWith(color: Colors.white),
                ),
              ),
            Positioned(
              bottom: 16,
              left: 0,
              right: 0,
              child: Center(
                child: GestureDetector(
                  onTap: _shoot,
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: widget.enabled ? CY.pink : CY.cardMuted,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 5),
                    ),
                    child: _busy
                        ? const Padding(
                            padding: EdgeInsets.all(20),
                            child: CircularProgressIndicator(color: CY.ink),
                          )
                        : const Icon(Icons.photo_camera_rounded, color: CY.ink),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
