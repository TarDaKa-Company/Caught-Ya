import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../game/join_link.dart';
import '../../game/models.dart';
import '../../game/session_controller.dart';
import '../../widgets/chunky.dart';
import '../../widgets/player_avatar.dart';

/// Screen 4 · Lobby: room code + QR, who has joined, host starts (R1, R4).
class LobbyScreen extends ConsumerWidget {
  const LobbyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final ctrl = ref.read(sessionProvider.notifier);
    final t = Theme.of(context).textTheme;
    // Everyone follows the host into the game.
    ref.listen(sessionProvider.select((s) => s.started), (_, started) {
      if (started) context.go('/play');
    });
    ref.listen(sessionProvider.select((s) => s.error), (_, err) {
      if (err == null) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      ref.read(sessionProvider.notifier).clearError();
    });

    return ScreenScaffold(
      title: 'Lobby',
      bottom: s.isHost
          ? ChunkyButton(
              label: s.canStart
                  ? 'Start game'
                  : 'Need ${RoomLimits.minPlayers - s.players.length} more',
              onPressed: s.canStart
                  ? () async {
                      await ctrl.startSession();
                      if (!s.online && context.mounted) context.go('/play');
                    }
                  : null,
            )
          : const ChunkyButton(label: 'Waiting for host…', onPressed: null),
      children: [
        ChunkyCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const TagChip('Room code'),
                    const SizedBox(height: 8),
                    Text(s.roomCode ?? '', style: t.headlineMedium?.copyWith(letterSpacing: 4)),
                  ],
                ),
              ),
              QrImageView(
                data: joinLink(s.roomCode!, webBase: kIsWeb ? Uri.base : null),
                size: 96,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Text('Players', style: t.titleLarge),
            const Spacer(),
            Text('${s.players.length}/${RoomLimits.maxPlayers}', style: t.titleMedium),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [for (final p in s.players) PlayerAvatar(player: p, showName: true)],
        ),
        const SizedBox(height: 20),
        if (s.isHost && !s.online)
          TextButton.icon(
            onPressed: s.players.length < RoomLimits.maxPlayers ? ctrl.addDemoPlayers : null,
            icon: const Icon(Icons.group_add_rounded),
            label: const Text('Add demo players (dev only)'),
          ),
        // TODO(R12, R23): host picks a question pack here.
      ],
    );
  }
}
