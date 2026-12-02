import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../game/album.dart';
import '../../game/models.dart';
import '../../game/scoring.dart';
import '../../game/session_controller.dart';
import '../../media/album_export.dart';
import '../../widgets/chunky.dart';
import '../../widgets/player_avatar.dart';
import '../../widgets/snap_photo.dart';
import 'snap_viewer.dart';

/// Screen 11 · Final: podium, titles, album review and export (R14, R37).
class FinalScreen extends ConsumerStatefulWidget {
  const FinalScreen({super.key});

  @override
  ConsumerState<FinalScreen> createState() => _FinalScreenState();
}

class _FinalScreenState extends ConsumerState<FinalScreen> {
  /// "Saving 3 of 12…" while exporting.
  String? _progress;

  List<List<Standing>> _ranks(SessionState s) => rankStandings([
    for (final p in s.players)
      Standing(
        p.id,
        s.totals[p.id] ?? 0,
        s.correctGuesses[p.id] ?? 0,
        s.funnyVotes[p.id] ?? 0,
      ),
  ]);

  String _names(SessionState s, Iterable<String> ids) =>
      ids.map((id) => s.playerById(id).name).join(' & ');

  /// Champion from the scores, the rest from the server.
  List<SessionTitle> _titles(SessionState s, Album? album) {
    final ranks = _ranks(s);
    return [
      if (ranks.isNotEmpty)
        SessionTitle(TitleKind.champion, [
          for (final st in ranks.first) st.playerId,
        ]),
      ...?album?.titles,
    ];
  }

  Future<void> _export(SessionState s, Album album) async {
    final titles = _titles(s, album);
    final photoOfNight = album.title(TitleKind.photoOfTheNight)?.snapId;
    final code = s.roomCode ?? 'room';
    final now = DateTime.now();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final date = '${now.day} ${months[now.month - 1]} ${now.year}';
    final ctrl = ref.read(sessionProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);

    try {
      setState(() => _progress = 'Making the cover…');
      final cards = <(String, Uint8List)>[
        (
          'caught-ya-$code-00-cover.jpg',
          await renderCover(
            subtitle:
                '$date · ${s.players.length} players · ${album.entries.length} photos',
            lines: [
              for (final t in titles)
                CoverLine(t.kind.label, _names(s, t.playerIds)),
            ],
          ),
        ),
      ];

      for (final (i, e) in album.entries.indexed) {
        if (!mounted) return;
        setState(
          () => _progress = 'Saving ${i + 1} of ${album.entries.length}…',
        );
        final bytes = await ctrl.photoBytes(e.snap);
        if (bytes == null) continue; // removed meanwhile
        final tagged = s.playerById(e.snap.taggedId).name;
        final snapper = s.playerById(e.snap.snapperId).name;
        final author = e.authorId == null
            ? null
            : s.playerById(e.authorId!).name;
        cards.add((
          'caught-ya-$code-${(i + 1).toString().padLeft(2, '0')}-round${e.roundNumber}.jpg',
          await renderPhotoCard(
            bytes,
            CardText(
              prompt: e.prompt,
              answer: e.answer,
              byline: [
                '$tagged, snapped by $snapper',
                if (author != null) 'answer by $author',
                'round ${e.roundNumber}',
              ].join(' · '),
              badge: e.snap.id == photoOfNight ? 'Photo of the Night' : null,
            ),
          ),
        ));
      }

      if (!mounted) return;
      setState(() => _progress = null);
      final share = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: CY.bg,
        constraints: const BoxConstraints(maxWidth: 480),
        builder: (_) =>
            _AlbumPreview(cards: [for (final (_, jpeg) in cards) jpeg]),
      );
      if (share != true) return;
      final result = await shareAlbum(cards, zipName: 'caught-ya-$code.zip');
      messenger.showSnackBar(
        SnackBar(
          content: Text(switch (result) {
            AlbumSaveResult.shared => 'Album shared (${cards.length} images).',
            AlbumSaveResult.downloaded =>
              'Album downloaded as caught-ya-$code.zip.',
            AlbumSaveResult.dismissed =>
              'Not saved. Tap Save the album to try again.',
          }),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Couldn’t save the album: $e')),
      );
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final albumAsync = ref.watch(albumProvider);
    final album = albumAsync.value;
    final t = Theme.of(context).textTheme;
    final ranks = _ranks(s);
    final champions = ranks.isEmpty ? <Standing>[] : ranks.first;
    final championNames = _names(s, champions.map((c) => c.playerId));
    final me = s.me;
    final mine = me == null || album == null
        ? <AlbumEntry>[]
        : album.photosOf(me.id);

    return ScreenScaffold(
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChunkyButton(
            label: _progress ?? 'Save the album',
            icon: Icons.download_rounded,
            onPressed: album == null || album.isEmpty || _progress != null
                ? null
                : () => _export(s, album),
          ),
          const SizedBox(height: 12),
          ChunkyButton(
            label: s.online ? 'Back home' : 'Play again',
            color: CY.card,
            onPressed: () {
              // Online rooms end with the session; the host makes a new one.
              if (s.online) {
                ref.read(sessionProvider.notifier).leaveRoom();
                return context.go('/');
              }
              ref.read(sessionProvider.notifier).startSession();
              context.go('/play');
            },
          ),
        ],
      ),
      children: [
        const TagChip('Final · podium & titles'),
        const SizedBox(height: 12),
        Text(
          '$championNames ${champions.length > 1 ? 'take' : 'takes'} the night',
          style: t.headlineMedium,
        ),
        const SizedBox(height: 20),
        _Podium(s: s, ranks: ranks),
        const SizedBox(height: 24),
        Text('Titles', style: t.titleLarge),
        const SizedBox(height: 10),
        for (final title in _titles(s, album)) ...[
          _TitleRow(s: s, title: title, album: album),
          const SizedBox(height: 8),
        ],
        if (albumAsync.isLoading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (albumAsync.hasError)
          Text(
            'Couldn’t load the album: ${albumAsync.error}',
            style: t.bodyMedium,
          ),
        if (album != null) ...[
          const SizedBox(height: 20),
          if (me?.isMinor ?? false)
            ChunkyCard(
              child: Text(
                'Photos of you were shown at the reveal and have been deleted. '
                'They’re never kept in the album.',
                style: t.bodyMedium,
              ),
            )
          else if (mine.isNotEmpty) ...[
            Text('Photos of you (${mine.length})', style: t.titleLarge),
            Text(
              'Tap one to remove it before anyone saves the album.',
              style: t.bodyMedium?.copyWith(color: CY.inkSoft),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: mine.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (_, i) => _Thumb(entry: mine[i], s: s, width: 90),
              ),
            ),
          ],
          const SizedBox(height: 24),
          Text('The album', style: t.titleLarge),
          const SizedBox(height: 4),
          if (album.isEmpty)
            Text('No photos made it into the album.', style: t.bodyMedium)
          else
            for (final group in _byRound(album.entries)) ...[
              const SizedBox(height: 12),
              _RoundHeader(s: s, entry: group.first),
              const SizedBox(height: 8),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.75,
                children: [for (final e in group) _Thumb(entry: e, s: s)],
              ),
            ],
        ],
      ],
    );
  }

  List<List<AlbumEntry>> _byRound(List<AlbumEntry> entries) {
    final groups = <int, List<AlbumEntry>>{};
    for (final e in entries) {
      (groups[e.roundNumber] ??= []).add(e);
    }
    return [for (final k in groups.keys.toList()..sort()) groups[k]!];
  }
}

class _Podium extends StatelessWidget {
  const _Podium({required this.s, required this.ranks});
  final SessionState s;
  final List<List<Standing>> ranks;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (place, height) in [(1, 90.0), (0, 130.0), (2, 70.0)])
          Expanded(
            child: place < ranks.length
                ? Column(
                    children: [
                      PlayerAvatar(
                        player: s.playerById(ranks[place].first.playerId),
                        showName: true,
                      ),
                      const SizedBox(height: 6),
                      Container(
                        height: height,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: place == 0 ? CY.teal : CY.pink,
                          border: Border.fromBorderSide(CY.border),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(10),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text('${place + 1}', style: t.headlineMedium),
                      ),
                    ],
                  )
                : const SizedBox(),
          ),
      ],
    );
  }
}

class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.s, required this.title, required this.album});
  final SessionState s;
  final SessionTitle title;
  final Album? album;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final photo = title.snapId == null
        ? null
        : album?.entries.where((e) => e.snap.id == title.snapId).firstOrNull;
    final ids = title.playerIds;
    return ChunkyCard(
      color: title.kind == TitleKind.champion ? CY.teal : CY.card,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.kind.label.toUpperCase(),
                  style: t.labelMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                  ),
                ),
                Text(
                  ids.map((id) => s.playerById(id).name).join(' & '),
                  style: t.titleMedium,
                ),
                Text(
                  title.kind.description,
                  style: t.bodySmall?.copyWith(
                    color: title.kind == TitleKind.champion
                        ? CY.ink
                        : CY.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (photo != null)
            SizedBox(
              width: 48,
              height: 60,
              child: SnapPhoto(
                snap: photo.snap,
                tagged: s.playerById(photo.snap.taggedId),
              ),
            )
          else
            // Overlapping avatars, up to three.
            SizedBox(
              width: 36.0 + 20 * (ids.take(3).length - 1),
              height: 36,
              child: Stack(
                children: [
                  for (final (i, id) in ids.take(3).indexed)
                    Positioned(
                      left: 20.0 * i,
                      child: PlayerAvatar(player: s.playerById(id), size: 36),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RoundHeader extends StatelessWidget {
  const _RoundHeader({required this.s, required this.entry});
  final SessionState s;
  final AlbumEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final wwi = entry.type == RoundType.whoWroteIt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TagChip(
          'Round ${entry.roundNumber} · ${wwi ? 'Who wrote it?' : 'Most likely to'}',
        ),
        const SizedBox(height: 6),
        Text(entry.prompt, style: t.titleMedium),
        if (entry.answer != null)
          Text(
            '“${entry.answer}”${entry.authorId == null ? '' : ' — ${s.playerById(entry.authorId!).name}'}',
            style: t.bodyLarge?.copyWith(color: CY.inkSoft),
          ),
      ],
    );
  }
}

class _Thumb extends ConsumerWidget {
  const _Thumb({required this.entry, required this.s, this.width});
  final AlbumEntry entry;
  final SessionState s;
  final double? width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GestureDetector(
      onTap: () => openSnapViewer(context, ref, entry.snap),
      child: SizedBox(
        width: width,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.fromBorderSide(CY.border),
          ),
          child: SnapPhoto(
            snap: entry.snap,
            tagged: s.playerById(entry.snap.taggedId),
          ),
        ),
      ),
    );
  }
}

/// Swipe through the rendered cards before sharing them.
class _AlbumPreview extends StatefulWidget {
  const _AlbumPreview({required this.cards});
  final List<Uint8List> cards;

  @override
  State<_AlbumPreview> createState() => _AlbumPreviewState();
}

class _AlbumPreviewState extends State<_AlbumPreview> {
  var _page = 0;
  final _pages = PageController();

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int delta) => _pages.animateToPage(
    (_page + delta).clamp(0, widget.cards.length - 1),
    duration: const Duration(milliseconds: 250),
    curve: Curves.easeOut,
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('Your album', style: t.titleLarge)),
                IconButton(
                  tooltip: 'Previous',
                  onPressed: _page == 0 ? null : () => _go(-1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  '${_page + 1} / ${widget.cards.length}',
                  style: t.titleSmall,
                ),
                IconButton(
                  tooltip: 'Next',
                  onPressed: _page == widget.cards.length - 1
                      ? null
                      : () => _go(1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.55,
              // Web/desktop: let a mouse drag swipe too (touch-only by default).
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                child: PageView.builder(
                  controller: _pages,
                  itemCount: widget.cards.length,
                  onPageChanged: (i) => setState(() => _page = i),
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Image.memory(widget.cards[i], fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            ChunkyButton(
              label: 'Share ${widget.cards.length} images',
              icon: Icons.ios_share_rounded,
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
        ),
      ),
    );
  }
}
