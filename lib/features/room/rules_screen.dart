import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../game/session_controller.dart';
import '../../widgets/chunky.dart';

/// Screen 3 · House rules and consent card (R3).
class RulesScreen extends ConsumerWidget {
  const RulesScreen({super.key});

  static const _rules = [
    (Icons.how_to_reg_rounded, 'Only players get snapped', 'Joining means you agree to be photographed by this room.'),
    (Icons.photo_camera_rounded, 'In-app camera only', 'No uploads from your gallery.'),
    (Icons.delete_outline_rounded, 'Your photos, your call', 'Remove any photo of yourself, no vote needed.'),
    (Icons.directions_walk_rounded, 'Walk, don’t run', 'No bathrooms, stairs or roads.'),
    (Icons.pause_circle_outline_rounded, 'Anyone can pause', 'Tap pause and the whole room stops.'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return ScreenScaffold(
      title: 'House rules',
      bottom: ChunkyButton(
        label: 'Caught, I’ll play',
        onPressed: () {
          ref.read(sessionProvider.notifier).agreeToRules();
          context.go('/lobby');
        },
      ),
      children: [
        Text('Before we play', style: t.headlineMedium),
        const SizedBox(height: 16),
        for (final (icon, title, body) in _rules) ...[
          ChunkyCard(
            child: Row(
              children: [
                Icon(icon, color: CY.tealDark, size: 28),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      Text(body, style: t.bodyMedium?.copyWith(color: CY.inkSoft)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}
