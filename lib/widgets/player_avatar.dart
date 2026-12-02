import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../game/models.dart';

const _avatarColors = [CY.teal, CY.pink, Color(0xFFB9B2D8), Color(0xFFF4D58D), CY.bgDeep];

/// A player's tag: lobby selfie (or initial) with an outline (R24).
class PlayerAvatar extends StatelessWidget {
  const PlayerAvatar({
    super.key,
    required this.player,
    this.size = 52,
    this.showName = false,
    this.selected = false,
    this.onTap,
  });

  final Player player;
  final double size;
  final bool showName;
  final bool selected;
  final VoidCallback? onTap;

  ImageProvider? get _image => player.selfieBytes != null
      ? MemoryImage(player.selfieBytes!)
      : player.selfieUrl != null
          ? NetworkImage(player.selfieUrl!)
          : null;

  @override
  Widget build(BuildContext context) {
    final color = _avatarColors[player.name.hashCode.abs() % _avatarColors.length];
    final avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: selected ? CY.red : CY.ink, width: selected ? 4 : CY.outline),
        image: _image == null ? null : DecorationImage(image: _image!, fit: BoxFit.cover),
      ),
      alignment: Alignment.center,
      child: _image == null
          ? Text(
              player.name.isEmpty ? '?' : player.name[0].toUpperCase(),
              style: Theme.of(context).textTheme.titleLarge,
            )
          : null,
    );

    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          avatar,
          if (showName) ...[
            const SizedBox(height: 4),
            Text(player.name, style: Theme.of(context).textTheme.labelMedium),
          ],
        ],
      ),
    );
  }
}
