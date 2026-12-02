import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../media/photo.dart';
import '../../widgets/chunky.dart';
import '../play/snap_camera.dart';
import '../../app/test_mode.dart';

/// Front camera in a sheet (R2, R24). Debug builds with no camera get a
/// labelled test image so the rest of the flow can be tested.
Future<Uint8List?> takeSelfie(BuildContext context, {String label = 'me'}) {
  final messenger = ScaffoldMessenger.of(context);
  return showModalBottomSheet<Uint8List?>(
    context: context,
    backgroundColor: CY.bg,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (ctx) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your tag selfie', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 12),
          AspectRatio(
            aspectRatio: 3 / 4,
            child: SnapCamera(
              front: true,
              onShot: (bytes, noFace) {
                if (noFace) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Couldn’t spot your face. Retake it so friends can tag you.',
                      ),
                    ),
                  );
                }
                Navigator.pop(
                  ctx,
                  bytes ??
                      (testMode
                          ? placeholderPhoto(label, seed: label.hashCode)
                          : null),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

/// Selfie row: current picture, a line of help, and a take/retake button.
class SelfieCard extends StatelessWidget {
  const SelfieCard({
    super.key,
    required this.onTake,
    this.bytes,
    this.url,
    this.help = 'It’s your tag, so friends can pick you after a snap.',
  });

  final Uint8List? bytes;
  final String? url;
  final String help;
  final VoidCallback onTake;

  @override
  Widget build(BuildContext context) {
    final ImageProvider? image = bytes != null
        ? MemoryImage(bytes!)
        : url != null
            ? NetworkImage(url!)
            : null;
    return ChunkyCard(
      child: Row(
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: CY.cardMuted,
            backgroundImage: image,
            child: image == null ? const Icon(Icons.face_rounded, color: CY.ink) : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              '${image == null ? 'Take your selfie' : 'Your selfie'}\n$help',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          IconButton.filled(
            style: IconButton.styleFrom(backgroundColor: CY.pink),
            tooltip: image == null ? 'Take selfie' : 'Retake selfie',
            icon: Icon(
              image == null ? Icons.photo_camera_rounded : Icons.refresh_rounded,
              color: CY.ink,
            ),
            onPressed: onTake,
          ),
        ],
      ),
    );
  }
}
