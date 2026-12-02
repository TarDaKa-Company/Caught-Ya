import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// True if ML Kit finds at least one face in the photo at [path]; null when
/// the check can't run here (desktop) or fails.
Future<bool?> hasFace(String path) async {
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return null;
  }
  final detector = FaceDetector(
    options: FaceDetectorOptions(
      performanceMode: FaceDetectorMode.fast,
      // Party snaps are often from across the room: accept small faces.
      minFaceSize: 0.05,
    ),
  );
  try {
    final faces = await detector.processImage(InputImage.fromFilePath(path));
    return faces.isNotEmpty;
  } catch (e) {
    debugPrint('Caught Ya!: face hint failed: $e');
    return null;
  } finally {
    await detector.close();
  }
}
