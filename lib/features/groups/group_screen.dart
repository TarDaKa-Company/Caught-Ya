import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme.dart';
import '../../data/account_repository.dart';
import '../../game/account.dart';
import '../../game/join_link.dart';
import '../../game/models.dart';
import '../../widgets/chunky.dart';
import '../../widgets/player_avatar.dart';

/// A saved friend group: members, invite, and its game.
class GroupScreen extends ConsumerWidget {
  const GroupScreen({super.key, required this.groupId});

  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(groupsProvider);
    final group = groups.value?.where((g) => g.id == groupId).firstOrNull;

    if (group == null) {
      return ScreenScaffold(
        leading: const HomeIfNoBack(),
        title: 'Group',
        children: [
          const SizedBox(height: 40),
          Center(
            child: groups.isLoading
                ? const CircularProgressIndicator()
                : const Text('You’re not in this group.'),
          ),
        ],
      );
    }
    return _GroupBody(group: group);
  }
}

class _GroupBody extends ConsumerWidget {
  const _GroupBody({required this.group});
  final GroupSummary group;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final name = await _askText(context, 'Rename group', group.name);
    if (name == null || name.isEmpty) return;
    await ref.read(accountRepoProvider).renameGroup(group.id, name);
    ref.invalidate(groupsProvider);
  }

  Future<void> _leave(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Leave ${group.name}?'),
        content: Text(group.members == 1
            ? 'You’re the last one, so the group will be deleted.'
            : 'You can come back with an invite link.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Leave')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(accountRepoProvider).leaveGroup(group.id);
    ref.invalidate(groupsProvider);
    if (context.mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final members = ref.watch(groupMembersProvider(group.id));
    final link = inviteLink(group.inviteCode, webBase: kIsWeb ? Uri.base : null);
    final live = group.liveCode != null;
    final inLobby = group.liveStatus == 'lobby';

    return ScreenScaffold(
      leading: const HomeIfNoBack(),
      title: group.name,
      actions: [
        PopupMenuButton<String>(
          tooltip: 'Group options',
          onSelected: (v) => v == 'rename' ? _rename(context, ref) : _leave(context, ref),
          itemBuilder: (_) => [
            if (group.isOwner) const PopupMenuItem(value: 'rename', child: Text('Rename')),
            const PopupMenuItem(value: 'leave', child: Text('Leave group')),
          ],
        ),
      ],
      bottom: !live
          ? ChunkyButton(
              label: 'Start a game',
              icon: Icons.play_arrow_rounded,
              onPressed: () => context.push('/host?group=${group.id}'),
            )
          : inLobby
              ? ChunkyButton(
                  label: 'Join the game',
                  icon: Icons.login_rounded,
                  color: CY.pink,
                  onPressed: () => context.push('/join/${group.liveCode}'),
                )
              : const ChunkyButton(label: 'Game in progress', onPressed: null),
      children: [
        if (live)
          ChunkyCard(
            color: inLobby ? CY.pink : CY.cardMuted,
            child: Row(
              children: [
                const Icon(Icons.celebration_rounded, color: CY.ink),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    inLobby
                        ? 'Game on! Room ${group.liveCode} is waiting for players.'
                        : 'A game is running right now. You can join the next one.',
                    style: t.titleMedium,
                  ),
                ),
              ],
            ),
          ),
        if (live) const SizedBox(height: 20),
        Row(
          children: [
            Text('Members', style: t.titleLarge),
            const Spacer(),
            Text('${group.members}', style: t.titleMedium),
          ],
        ),
        const SizedBox(height: 12),
        members.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('Couldn’t load members. ($e)'),
          data: (list) => Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final m in list)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PlayerAvatar(
                      player: Player(id: m.userId, name: m.name, selfieUrl: m.selfieUrl),
                      showName: true,
                    ),
                    if (m.isOwner)
                      Text('owner', style: t.labelSmall?.copyWith(color: CY.inkMuted)),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        ChunkyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TagChip('Invite friends'),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.inviteCode,
                          style: t.headlineSmall?.copyWith(letterSpacing: 3),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Scan the code or share the link.',
                          style: t.bodyMedium?.copyWith(color: CY.inkSoft),
                        ),
                      ],
                    ),
                  ),
                  QrImageView(data: link, size: 96),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('Share link'),
                    onPressed: () => SharePlus.instance.share(ShareParams(
                      text: 'Join ${group.name} on Caught Ya! $link',
                    )),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Copy'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: link));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Invite link copied')),
                        );
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<String?> _askText(BuildContext context, String title, String initial) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(title: title, initial: initial, hint: 'Group name'),
    );

/// A one-field dialog. Owns its controller, so it's disposed only after the
/// dialog has finished closing.
class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.hint,
    this.initial = '',
    this.action = 'Save',
    this.maxLength = 40,
    this.validate,
  });

  final String title;
  final String hint;
  final String initial;
  final String action;
  final int? maxLength;

  /// Returns the value to return, or null to show [_error].
  final String? Function(String)? validate;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _c = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _c.text.trim();
    if (widget.validate == null) {
      Navigator.pop(context, text);
      return;
    }
    final value = widget.validate!(text);
    if (value == null) {
      setState(() => _error = 'That’s not a group invite.');
    } else {
      Navigator.pop(context, value);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _c,
          autofocus: true,
          maxLength: widget.maxLength,
          decoration: InputDecoration(hintText: widget.hint, errorText: _error),
          onSubmitted: (_) => _submit(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: _submit, child: Text(widget.action)),
        ],
      );
}

/// "New group": asks for a name, creates it and opens it.
Future<void> createGroupFlow(BuildContext context, WidgetRef ref) async {
  final name = await _askText(context, 'Name your group', '');
  if (name == null || name.isEmpty) return;
  try {
    final id = await ref.read(accountRepoProvider).createGroup(name);
    ref.invalidate(groupsProvider);
    if (context.mounted) context.push('/group/$id');
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Couldn’t create the group. ($e)')));
    }
  }
}

/// "Join a group": asks for an invite code or link, then shows the invite.
Future<void> joinGroupFlow(BuildContext context) async {
  final code = await showDialog<String>(
    context: context,
    builder: (_) => const _TextDialog(
      title: 'Join a group',
      hint: 'Invite code or link',
      action: 'Next',
      maxLength: null,
      validate: inviteCodeFrom,
    ),
  );
  if (code != null && context.mounted) context.push('/invite/$code');
}
