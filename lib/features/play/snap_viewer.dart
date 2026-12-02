import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../game/models.dart';
import '../../game/session_controller.dart';
import '../../widgets/snap_photo.dart';

/// Full-size photo, with Remove for the person in it or its snapper (R13).
Future<void> openSnapViewer(BuildContext context, WidgetRef ref, Snap snap) async {
  final s = ref.read(sessionProvider);
  final mine = snap.taggedId == s.me?.id || snap.snapperId == s.me?.id;
  final remove = await showDialog<bool>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: CY.bg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: SnapPhoto(snap: snap, tagged: s.playerById(snap.taggedId)),
            ),
            const SizedBox(height: 10),
            Text(
              '${s.playerById(snap.taggedId).name} · snapped by ${s.playerById(snap.snapperId).name}',
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (mine)
                  TextButton.icon(
                    onPressed: () => Navigator.pop(ctx, true),
                    icon: const Icon(Icons.delete_outline_rounded, color: CY.red),
                    label: const Text('Remove', style: TextStyle(color: CY.red)),
                  ),
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Close')),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  if (remove == true && context.mounted) await confirmRemovePhoto(context, ref, snap);
}

Future<void> confirmRemovePhoto(BuildContext context, WidgetRef ref, Snap snap) async {
  final s = ref.read(sessionProvider);
  if (snap.taggedId != s.me?.id && snap.snapperId != s.me?.id) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Remove this photo?'),
      content: const Text('It’s deleted for everyone and won’t be in the album.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
      ],
    ),
  );
  if (ok == true) {
    await ref.read(sessionProvider.notifier).removeMyPhoto(snap.id);
    ref.invalidate(albumProvider);
  }
}
