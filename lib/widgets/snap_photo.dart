import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../game/models.dart';
import 'player_avatar.dart';

/// A snap's photo with the tagged player's avatar in the corner.
/// Falls back to the big avatar while the photo uploads or if it's removed.
class SnapPhoto extends StatelessWidget {
  const SnapPhoto({super.key, required this.snap, required this.tagged});

  final Snap snap;
  final Player tagged;

  @override
  Widget build(BuildContext context) {
    final ImageProvider? image = snap.bytes != null
        ? MemoryImage(snap.bytes!)
        : snap.photoUrl != null
        ? NetworkImage(snap.photoUrl!)
        : null;

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        color: CY.bgDeep,
        child: image == null
            ? Center(child: PlayerAvatar(player: tagged, size: 40))
            : Stack(
                fit: StackFit.expand,
                children: [
                  Image(
                    image: image,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) =>
                        Center(child: PlayerAvatar(player: tagged, size: 40)),
                  ),
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: PlayerAvatar(player: tagged, size: 24),
                  ),
                  if (snap.unclear)
                    const Positioned(
                      right: 4,
                      top: 4,
                      child: Tooltip(
                        message: 'No face spotted: the room can check this one',
                        child: CircleAvatar(
                          radius: 11,
                          backgroundColor: CY.card,
                          child: Text(
                            '?',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: CY.ink,
                            ),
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
