import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../game/models.dart';
import '../../game/session_controller.dart';
import '../../widgets/chunky.dart';
import '../../widgets/player_avatar.dart';
import '../../widgets/snap_photo.dart';
import 'snap_camera.dart';
import 'snap_viewer.dart';

/// Screens 5–10. The phase comes from session state (the server, online),
/// so this widget only switches on it. Online, any phone whose countdown
/// runs out nudges the server on.
class PlayScreen extends ConsumerStatefulWidget {
  const PlayScreen({super.key});

  @override
  ConsumerState<PlayScreen> createState() => _PlayScreenState();
}

class _PlayScreenState extends ConsumerState<PlayScreen> {
  Timer? _ticker;
  String? _nudged;
  DateTime? _nudgedAt;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _checkDeadline(),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _checkDeadline() {
    final s = ref.read(sessionProvider);
    final end = s.deadline;
    if (!s.online || s.paused || end == null) return;
    final key = '${s.roundId}/${s.phase.name}';
    // Nudge once per phase, but try again every few seconds if the room
    // hasn't moved on (e.g. this phone was offline when the timer ran out).
    if (_nudged == key &&
        DateTime.now().difference(_nudgedAt!) < const Duration(seconds: 4)) {
      return;
    }
    // Small grace so the server clock has passed the deadline too.
    if (DateTime.now().isAfter(end.add(const Duration(milliseconds: 600)))) {
      _nudged = key;
      _nudgedAt = DateTime.now();
      ref.read(sessionProvider.notifier).deadlinePassed(s.phase);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider.select((s) => s.finished), (_, done) {
      if (done) context.go('/final');
    });
    ref.listen(sessionProvider.select((s) => s.error), (_, err) {
      if (err == null) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      ref.read(sessionProvider.notifier).clearError();
    });
    final paused = ref.watch(sessionProvider.select((s) => s.paused));
    if (paused) return const _Paused();
    final phase = ref.watch(sessionProvider.select((s) => s.phase));
    return switch (phase) {
      Phase.intro => const _RoundIntro(),
      Phase.answer => const _Answer(),
      Phase.hunt => const _Hunt(),
      Phase.reveal => const _Reveal(),
      Phase.vote => const _Vote(),
      Phase.scoreboard => const _Scoreboard(),
    };
  }
}

String _roundLabel(SessionState s) {
  final type = s.round.type == RoundType.whoWroteIt
      ? 'Who wrote it?'
      : 'Most likely to';
  final dbl = s.round.doublePoints ? ' · double points' : '';
  return 'Round ${s.round.number} of ${sessionSchedule.length} · $type$dbl';
}

String _roleName(Role r) => switch (r) {
  Role.innocent => 'Innocent',
  Role.decoy => 'Decoy',
  Role.detective => 'Detective',
  Role.accomplice => 'Accomplice',
  Role.bodyguard => 'Bodyguard',
  Role.starSnapper => 'Star Snapper',
};

String _roleHint(Role r) => switch (r) {
  Role.innocent => 'Act guilty. Every wrong guess on you is +1.',
  Role.decoy => 'Look guilty! +2 for each player who locks you in.',
  Role.detective => 'You’ll get one name that’s cleared. Right +1, wrong −1.',
  Role.accomplice => 'You know the author. +1 for each wrong guess.',
  Role.bodyguard => 'Protect one player. If it’s the author, you get +2.',
  Role.starSnapper => 'Your snaps get a star. Funniest snap pays +4.',
};

/// Counts down to the server deadline (online) or from [duration] (demo).
/// Display only: the server owns the real deadline (R8).
class _Countdown extends StatefulWidget {
  const _Countdown(this.duration, {this.deadline});
  final Duration duration;
  final DateTime? deadline;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late final _end = DateTime.now().add(widget.duration);
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = (widget.deadline ?? _end).difference(DateTime.now());
    final secs = left.isNegative ? 0 : left.inSeconds + 1;
    return TagChip('⏱ ${secs}s', color: secs <= 10 ? CY.pink : CY.card);
  }
}

/// Untimed phases: the host moves the room on. In demo mode anyone can.
Widget _next(WidgetRef ref, SessionState s, String label) =>
    !s.online || s.isHost
    ? ChunkyButton(
        label: label,
        onPressed: ref.read(sessionProvider.notifier).advance,
      )
    : const ChunkyButton(label: 'Waiting for host…', onPressed: null);

/// Timed phases: the server deadline moves the room on. The host may skip.
Widget _timed(
  WidgetRef ref,
  SessionState s,
  String demoLabel,
  String waitLabel,
) {
  if (!s.online) return _next(ref, s, demoLabel);
  if (s.isHost) {
    return ChunkyButton(
      label: 'Skip timer',
      color: CY.card,
      onPressed: ref.read(sessionProvider.notifier).advance,
    );
  }
  return ChunkyButton(label: waitLabel, onPressed: null);
}

/// Pause control for every player (R17).
class _PauseButton extends ConsumerWidget {
  const _PauseButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(sessionProvider.select((s) => s.online))) {
      return const SizedBox();
    }
    return IconButton(
      tooltip: 'Pause for everyone',
      icon: const Icon(Icons.pause_circle_outline_rounded, color: CY.ink),
      onPressed: () => ref.read(sessionProvider.notifier).setPaused(true),
    );
  }
}

class _Paused extends ConsumerWidget {
  const _Paused();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return ScreenScaffold(
      bottom: ChunkyButton(
        label: 'Resume',
        onPressed: () => ref.read(sessionProvider.notifier).setPaused(false),
      ),
      children: [
        const SizedBox(height: 80),
        const Icon(
          Icons.pause_circle_filled_rounded,
          size: 96,
          color: CY.tealDark,
        ),
        const SizedBox(height: 16),
        Text(
          'Game paused',
          style: t.headlineMedium,
          textAlign: TextAlign.center,
        ),
        Text(
          'Everyone’s phone is paused. The timer restarts on resume.',
          textAlign: TextAlign.center,
          style: t.bodyLarge,
        ),
      ],
    );
  }
}

// ---- 5 · Round intro ------------------------------------------------------

class _RoundIntro extends ConsumerWidget {
  const _RoundIntro();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final t = Theme.of(context).textTheme;
    final wwi = s.round.type == RoundType.whoWroteIt;
    return ScreenScaffold(
      bottom: _timed(
        ref,
        s,
        wwi ? 'Write my answer' : 'Start the hunt',
        'Get ready…',
      ),
      children: [
        Row(
          children: [
            Expanded(child: TagChip(_roundLabel(s))),
            if (s.online) _Countdown(Duration.zero, deadline: s.deadline),
            const _PauseButton(),
          ],
        ),
        const SizedBox(height: 24),
        Text(wwi ? 'WHO\nWROTE IT?' : 'MOST\nLIKELY TO', style: t.displayLarge),
        const SizedBox(height: 24),
        ChunkyCard(
          color: CY.teal,
          child: Text(s.prompt, style: t.titleLarge),
        ),
        const SizedBox(height: 20),
        Text(
          wwi
              ? 'Write an answer. One gets picked, anonymously.'
              : 'Snap three people, lock in the one who fits.',
          style: t.bodyLarge?.copyWith(color: CY.inkSoft),
        ),
      ],
    );
  }
}

// ---- 6 · Answer (Who Wrote It only) ---------------------------------------

class _Answer extends ConsumerStatefulWidget {
  const _Answer();

  @override
  ConsumerState<_Answer> createState() => _AnswerState();
}

class _AnswerState extends ConsumerState<_Answer> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final t = Theme.of(context).textTheme;
    return ScreenScaffold(
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChunkyButton(
            label: s.myAnswer != null && s.online
                ? 'Answer in ✓ (tap to update)'
                : 'Lock answer',
            onPressed: _text.text.trim().isEmpty
                ? null
                : () async {
                    final c = ref.read(sessionProvider.notifier);
                    await c.submitAnswer(_text.text.trim());
                    if (!s.online) await c.advance();
                  },
          ),
          if (s.online && s.isHost)
            TextButton(
              onPressed: ref.read(sessionProvider.notifier).advance,
              child: const Text('Skip timer'),
            ),
        ],
      ),
      children: [
        Row(
          children: [
            Expanded(child: TagChip(_roundLabel(s))),
            _Countdown(Timers.answer, deadline: s.deadline),
            const _PauseButton(),
          ],
        ),
        const SizedBox(height: 20),
        Text(s.prompt, style: t.headlineMedium),
        const SizedBox(height: 16),
        TextField(
          controller: _text,
          maxLines: 4,
          maxLength: 120,
          decoration: const InputDecoration(
            hintText: 'Nobody will see your name…',
          ),
          onChanged: (_) => setState(() {}),
        ),
        Text(
          'Answers are lower-cased so your writing style doesn’t give you away.',
          style: t.bodySmall?.copyWith(color: CY.inkMuted),
        ),
      ],
    );
  }
}

// ---- 7 · Hunt ---------------------------------------------------------------

class _Hunt extends ConsumerWidget {
  const _Hunt();

  Future<void> _tagSheet(
    BuildContext context,
    WidgetRef ref,
    Uint8List? photo,
    bool noFace,
  ) async {
    final s = ref.read(sessionProvider);
    final taken = s.mySnaps.map((x) => x.taggedId).toSet();
    final options = s.players
        .where((p) => p.id != s.me!.id && !taken.contains(p.id))
        .toList();
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: CY.bg,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (ctx) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Who’s in the shot?',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            if (noFace)
              Text(
                'No face spotted. It still counts; the room can check it at the reveal.',
                style: Theme.of(
                  ctx,
                ).textTheme.bodyMedium?.copyWith(color: CY.inkSoft),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final p in options)
                  PlayerAvatar(
                    player: p,
                    showName: true,
                    size: 60,
                    onTap: () => Navigator.pop(ctx, p.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (picked != null) {
      ref
          .read(sessionProvider.notifier)
          .takeSnap(picked, photo: photo, unclear: noFace);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final ctrl = ref.read(sessionProvider.notifier);
    final t = Theme.of(context).textTheme;
    final wwi = s.round.type == RoundType.whoWroteIt;
    final full = s.mySnaps.length >= RoomLimits.snapsPerRound;

    return ScreenScaffold(
      bottom: _timed(
        ref,
        s,
        s.myLockIn == null ? 'End hunt (dev)' : 'Locked in · end hunt (dev)',
        s.myLockIn == null ? 'Hunting…' : 'Locked in ✓',
      ),
      children: [
        Row(
          children: [
            Expanded(child: TagChip(_roundLabel(s))),
            _Countdown(
              wwi ? Timers.whoWroteItHunt : Timers.mostLikelyToHunt,
              deadline: s.deadline,
            ),
            const _PauseButton(),
          ],
        ),
        if (wwi) ...[const SizedBox(height: 14), _RoleCard(s: s)],
        const SizedBox(height: 14),
        ChunkyCard(
          color: CY.teal,
          child: Text(
            wwi ? '“${s.anonymousAnswer}”' : s.prompt,
            style: t.titleLarge,
          ),
        ),
        const SizedBox(height: 14),
        AspectRatio(
          aspectRatio: 3 / 4,
          child: SnapCamera(
            enabled: !full,
            onShot: (photo, noFace) => _tagSheet(context, ref, photo, noFace),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          full
              ? 'Pick the one that counts. Only you will see it.'
              : 'Snap ${RoomLimits.snapsPerRound - s.mySnaps.length} more. Each one a different player.',
          style: t.titleMedium,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (var i = 0; i < RoomLimits.snapsPerRound; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: i < s.mySnaps.length
                      ? _SnapSlot(
                          snap: s.mySnaps[i],
                          player: s.playerById(s.mySnaps[i].taggedId),
                          locked: s.myLockIn?.targetId == s.mySnaps[i].taggedId,
                          onLock: s.canLockIn
                              ? () => ctrl.lockIn(s.mySnaps[i].taggedId)
                              : null,
                          onRetake: () => ctrl.retakeSnap(s.mySnaps[i].id),
                        )
                      : const _EmptySlot(),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _SnapSlot extends StatelessWidget {
  const _SnapSlot({
    required this.snap,
    required this.player,
    required this.locked,
    this.onLock,
    this.onRetake,
  });

  final Snap snap;
  final Player player;
  final bool locked;
  final VoidCallback? onLock;
  final VoidCallback? onRetake;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onLock,
      onLongPress: onRetake,
      child: ChunkyCard(
        color: locked ? CY.pink : CY.card,
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            SizedBox(
              height: 64,
              width: double.infinity,
              child: SnapPhoto(snap: snap, tagged: player),
            ),
            const SizedBox(height: 6),
            Text(player.name, overflow: TextOverflow.ellipsis),
            Text(
              locked ? 'LOCKED' : (onLock != null ? 'tap to lock' : ''),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptySlot extends StatelessWidget {
  const _EmptySlot();

  @override
  Widget build(BuildContext context) => ChunkyCard(
    color: CY.cardMuted,
    padding: const EdgeInsets.all(10),
    child: const SizedBox(
      height: 78,
      child: Center(child: Icon(Icons.add_a_photo_outlined)),
    ),
  );
}

// ---- 8 · Reveal -------------------------------------------------------------

class _Reveal extends ConsumerWidget {
  const _Reveal();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final t = Theme.of(context).textTheme;
    final wwi = s.round.type == RoundType.whoWroteIt;
    final points = s.lastRound?.points ?? {};

    Player? headline;
    if (wwi && s.authorId != null) {
      headline = s.playerById(s.authorId!);
    } else if (points.isNotEmpty) {
      final votes = <String, int>{};
      for (final snap in s.roundSnaps) {
        votes[snap.taggedId] = (votes[snap.taggedId] ?? 0) + 1;
      }
      final top = votes.entries
          .reduce((a, b) => a.value >= b.value ? a : b)
          .key;
      headline = s.playerById(top);
    }

    return ScreenScaffold(
      bottom: _next(ref, s, 'Vote funniest snap'),
      children: [
        TagChip(_roundLabel(s)),
        const SizedBox(height: 16),
        Text(wwi ? 'It was…' : 'The room picked…', style: t.titleLarge),
        const SizedBox(height: 10),
        if (headline != null)
          Center(
            child: PlayerAvatar(
              player: headline,
              size: 110,
              showName: true,
              selected: true,
            ),
          ),
        const SizedBox(height: 20),
        Text('All snaps (${s.roundSnaps.length})', style: t.titleMedium),
        const SizedBox(height: 10),
        _SnapGrid(
          snaps: s.roundSnaps,
          s: s,
          canTapOwn: true,
          onTap: (snap) => openSnapViewer(context, ref, snap),
        ),
        const SizedBox(height: 10),
        // TODO(R16): dispute a tag, decided by room vote.
        Text(
          'Tap a photo to see it. You can remove any photo of yourself.',
          style: t.bodySmall?.copyWith(color: CY.inkMuted),
        ),
      ],
    );
  }
}

class _SnapGrid extends StatelessWidget {
  const _SnapGrid({
    required this.snaps,
    required this.s,
    this.onTap,
    this.selected,
    this.canTapOwn = false,
  });

  final List<Snap> snaps;
  final SessionState s;
  final ValueChanged<Snap>? onTap;
  final String? selected;

  /// Voting can't pick your own snap; viewing can.
  final bool canTapOwn;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 0.8,
      children: [
        for (final snap in snaps)
          GestureDetector(
            onTap: onTap == null || (!canTapOwn && snap.snapperId == s.me?.id)
                ? null
                : () => onTap!(snap),
            child: ChunkyCard(
              color: snap.id == selected ? CY.pink : CY.card,
              padding: const EdgeInsets.all(6),
              child: Column(
                children: [
                  Expanded(
                    child: SnapPhoto(
                      snap: snap,
                      tagged: s.playerById(snap.taggedId),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'by ${s.playerById(snap.snapperId).name}',
                    style: Theme.of(context).textTheme.labelSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ---- 9 · Vote ---------------------------------------------------------------

class _Vote extends ConsumerStatefulWidget {
  const _Vote();

  @override
  ConsumerState<_Vote> createState() => _VoteState();
}

class _VoteState extends ConsumerState<_Vote> {
  String? _pick;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final t = Theme.of(context).textTheme;
    return ScreenScaffold(
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChunkyButton(
            label: s.online && s.myVote != null && s.myVote == _pick
                ? 'Voted ✓'
                : 'Vote',
            onPressed: _pick == null || (s.online && s.myVote == _pick)
                ? null
                : () => ref.read(sessionProvider.notifier).voteFunniest(_pick!),
          ),
          if (s.online && s.isHost)
            TextButton(
              onPressed: ref.read(sessionProvider.notifier).advance,
              child: const Text('Skip timer'),
            ),
        ],
      ),
      children: [
        Row(
          children: [
            Expanded(child: TagChip(_roundLabel(s))),
            if (s.online) _Countdown(Duration.zero, deadline: s.deadline),
          ],
        ),
        const SizedBox(height: 16),
        Text('Which snap made you laugh most?', style: t.headlineMedium),
        Text(
          'You can’t vote for your own.',
          style: t.bodyMedium?.copyWith(color: CY.inkMuted),
        ),
        const SizedBox(height: 16),
        _SnapGrid(
          snaps: s.roundSnaps,
          s: s,
          selected: _pick,
          onTap: (snap) => setState(() => _pick = snap.id),
        ),
      ],
    );
  }
}

// ---- 10 · Scoreboard --------------------------------------------------------

class _Scoreboard extends ConsumerWidget {
  const _Scoreboard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final t = Theme.of(context).textTheme;
    final round = s.lastRound?.points ?? {};
    final rows = [...s.players]
      ..sort((a, b) => (s.totals[b.id] ?? 0).compareTo(s.totals[a.id] ?? 0));
    final last = s.roundIndex + 1 >= sessionSchedule.length;

    return ScreenScaffold(
      bottom: _next(ref, s, last ? 'See the podium' : 'Next round'),
      children: [
        TagChip('Scoreboard'),
        const SizedBox(height: 12),
        Text('After round ${s.round.number}', style: t.headlineMedium),
        const SizedBox(height: 16),
        for (final (i, p) in rows.indexed) ...[
          ChunkyCard(
            color: p.id == s.me?.id ? CY.teal : CY.card,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Text('${i + 1}', style: t.titleMedium),
                ),
                PlayerAvatar(player: p, size: 36),
                const SizedBox(width: 12),
                Expanded(child: Text(p.name, style: t.titleMedium)),
                Text(
                  '${(round[p.id] ?? 0) >= 0 ? '+' : ''}${round[p.id] ?? 0}',
                  style: t.bodyMedium?.copyWith(color: CY.inkSoft),
                ),
                const SizedBox(width: 12),
                TagChip('${s.totals[p.id] ?? 0}'),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// Secret role for this Who Wrote It round (dealt when the hunt starts).
class _RoleCard extends StatelessWidget {
  const _RoleCard({required this.s});
  final SessionState s;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final author = s.isAuthor;
    final title = author ? 'You wrote it!' : _roleName(s.myRole);
    final hint = author
        ? 'Blend in. Snap and lock in like everyone else. +2 for every wrong guess.'
        : _roleHint(s.myRole);
    final info = s.roleInfo == null
        ? null
        : switch (s.myRole) {
            Role.detective => '${s.playerById(s.roleInfo!).name} is cleared.',
            Role.accomplice =>
              '${s.playerById(s.roleInfo!).name} wrote it. Don’t lock them in.',
            _ => null,
          };
    return ChunkyCard(
      color: author || s.myRole != Role.innocent ? CY.pink : CY.card,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.titleLarge),
          Text(hint, style: t.bodyMedium),
          if (info != null)
            Text(
              info,
              style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w900),
            ),
        ],
      ),
    );
  }
}
