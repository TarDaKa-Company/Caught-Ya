import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/account_repository.dart';
import '../../data/backend.dart';
import '../../game/account.dart';
import '../../game/models.dart';
import '../../widgets/chunky.dart';
import '../../widgets/player_avatar.dart';
import '../groups/group_screen.dart';

/// Screen 1 · Home: your groups, plus a quick one-off room.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final profile = ref.watch(accountProvider.select((s) => s.profile));

    return ScreenScaffold(
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChunkyButton(
            label: 'Quick room',
            icon: Icons.add_rounded,
            onPressed: () => context.push('/host'),
          ),
          const SizedBox(height: 14),
          ChunkyButton(
            label: 'Join with a code',
            icon: Icons.qr_code_scanner_rounded,
            color: CY.card,
            onPressed: () => context.push('/join'),
          ),
        ],
      ),
      children: [
        Row(
          children: [
            const TagChip('A party photo game'),
            const Spacer(),
            if (profile != null)
              Tooltip(
                message: 'Your profile',
                child: PlayerAvatar(
                  player: Player(
                    id: profile.id,
                    name: profile.name ?? '?',
                    selfieUrl: profile.selfieUrl,
                  ),
                  size: 44,
                  onTap: () => context.push('/profile'),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('Caught ', style: t.displayMedium),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              decoration: BoxDecoration(
                color: CY.teal,
                borderRadius: BorderRadius.circular(14),
                border: Border.fromBorderSide(CY.border),
              ),
              child: Text('Ya!', style: t.displayMedium?.copyWith(color: Colors.white)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          profile?.name == null
              ? 'Read the prompt, hunt your friends, snap the guilty one.'
              : 'Hey ${profile!.name}! Pick a group or start a quick room.',
          style: t.titleMedium?.copyWith(color: CY.inkSoft, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 24),
        if (Backend.enabled) const _Groups(),
      ],
    );
  }
}

class _Groups extends ConsumerWidget {
  const _Groups();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final groups = ref.watch(groupsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('Your groups', style: t.titleLarge),
            const Spacer(),
            IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => ref.invalidate(groupsProvider),
            ),
          ],
        ),
        const SizedBox(height: 8),
        groups.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Text('Couldn’t load your groups. ($e)'),
          data: (list) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (list.isEmpty)
                ChunkyCard(
                  color: CY.cardMuted,
                  child: Text(
                    'Make a group for the friends you play with. Anyone in it '
                    'can start a game and everyone gets the room straight away.',
                    style: t.bodyMedium,
                  ),
                ),
              for (final g in list) ...[
                _GroupTile(group: g),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.group_add_rounded),
                label: const Text('New group'),
                onPressed: () => createGroupFlow(context, ref),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.link_rounded),
                label: const Text('Join a group'),
                onPressed: () => joinGroupFlow(context),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group});
  final GroupSummary group;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final lobby = group.liveStatus == 'lobby';
    final playing = group.liveStatus == 'playing';
    return GestureDetector(
      onTap: () => context.push('/group/${group.id}'),
      child: ChunkyCard(
        color: lobby ? CY.pink : CY.card,
        child: Row(
          children: [
            const Icon(Icons.groups_rounded, color: CY.ink, size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(group.name, style: t.titleMedium),
                  Text(
                    lobby
                        ? 'Game on! Tap to join'
                        : playing
                            ? 'Game in progress'
                            : group.members == 1
                                ? 'Just you so far'
                                : '${group.members} members',
                    style: t.bodyMedium?.copyWith(color: CY.inkSoft),
                  ),
                ],
              ),
            ),
            if (lobby)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: CY.ink),
                onPressed: () => context.push('/join/${group.liveCode}'),
                child: const Text('Join'),
              )
            else
              const Icon(Icons.chevron_right_rounded, color: CY.ink),
          ],
        ),
      ),
    );
  }
}
