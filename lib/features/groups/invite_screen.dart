import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/account_repository.dart';
import '../../game/account.dart';
import '../../widgets/chunky.dart';

final _previewProvider = FutureProvider.autoDispose.family<GroupPreview?, String>(
  (ref, code) => ref.read(accountRepoProvider).previewGroup(code),
);

/// Where a group invite link lands: shows the group, then joins it.
class InviteScreen extends ConsumerStatefulWidget {
  const InviteScreen({super.key, required this.code});
  final String code;

  @override
  ConsumerState<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends ConsumerState<InviteScreen> {
  bool _busy = false;

  Future<void> _join() async {
    setState(() => _busy = true);
    try {
      final id = await ref.read(accountRepoProvider).joinGroup(widget.code);
      ref.invalidate(groupsProvider);
      if (mounted) context.go('/group/$id');
    } catch (e) {
      if (mounted) {
        final full = '$e'.contains('group_full');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(full ? 'That group is full.' : 'Couldn’t join. Try again. ($e)'),
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final preview = ref.watch(_previewProvider(widget.code));
    final p = preview.value;

    return ScreenScaffold(
      leading: const HomeIfNoBack(),
      title: 'Group invite',
      bottom: p == null
          ? ChunkyButton(label: 'Back home', color: CY.card, onPressed: () => context.go('/'))
          : p.alreadyIn
              ? ChunkyButton(label: 'Open group', onPressed: _busy ? null : _join)
              : ChunkyButton(label: 'Join ${p.name}', onPressed: _busy ? null : _join),
      children: [
        const SizedBox(height: 24),
        preview.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('Couldn’t load the invite. ($e)'),
          data: (p) => p == null
              ? Text('This invite doesn’t work any more. Ask for a new link.',
                  style: t.titleMedium)
              : ChunkyCard(
                  color: CY.pink,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const TagChip('You’re invited'),
                      const SizedBox(height: 12),
                      Text(p.name, style: t.headlineMedium),
                      const SizedBox(height: 4),
                      Text(
                        p.members == 1 ? '1 member' : '${p.members} members',
                        style: t.titleMedium,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        p.alreadyIn
                            ? 'You’re already in this group.'
                            : 'Members can start games for the group and everyone '
                                'gets the room straight away.',
                        style: t.bodyMedium,
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
