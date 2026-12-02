import 'dart:typed_data';

import 'package:supabase/supabase.dart';

import '../game/album.dart';
import '../game/models.dart';

/// Everything one phone can see about its room right now.
class RoomSnapshot {
  RoomSnapshot({
    required this.roomId,
    required this.code,
    required this.status,
    required this.paused,
    required this.hostUserId,
    required this.players,
    required this.me,
    this.iAgreed = false,
    this.round,
    this.myRole = Role.innocent,
    this.iAmAuthor = false,
    this.roleInfo,
    this.mySnaps = const [],
    this.myLockIn,
    this.myAnswer,
    this.myVote,
    this.roundSnaps = const [],
    this.roundPoints = const {},
    this.totals = const {},
    this.correctGuesses = const {},
    this.funnyVotes = const {},
  });

  final String roomId;
  final String code;
  final String status; // lobby | playing | finished
  final bool paused;
  final String hostUserId;
  final List<Player> players;
  final Player me;

  /// This player agreed to the house rules (stored on the server, so a
  /// reload doesn't ask again).
  final bool iAgreed;
  final RoundRow? round;
  final Role myRole;
  final bool iAmAuthor;
  final String? roleInfo;
  final List<Snap> mySnaps;
  final LockIn? myLockIn;
  final String? myAnswer;
  final String? myVote;
  final List<Snap> roundSnaps;
  final Map<String, int> roundPoints;
  final Map<String, int> totals;
  final Map<String, int> correctGuesses;
  final Map<String, int> funnyVotes;
}

class RoundRow {
  RoundRow(this.id, this.number, this.type, this.prompt, this.phase, this.endsAt,
      this.anonymousAnswer, this.authorId, this.doublePoints);

  final String id;
  final int number;
  final RoundType type;
  final String prompt;
  final Phase phase;
  final DateTime? endsAt;
  final String? anonymousAnswer;
  final String? authorId;
  final bool doublePoints;

  factory RoundRow.fromJson(Map<String, dynamic> j) => RoundRow(
        j['id'] as String,
        j['number'] as int,
        j['type'] == 'who_wrote_it' ? RoundType.whoWroteIt : RoundType.mostLikelyTo,
        j['prompt'] as String,
        Phase.values.byName(j['phase'] as String),
        j['phase_ends_at'] == null ? null : DateTime.parse(j['phase_ends_at'] as String),
        j['anonymous_answer'] as String?,
        j['author_player_id'] as String?,
        j['double_points'] as bool,
      );
}

Role _role(String? s) => switch (s) {
      'decoy' => Role.decoy,
      'detective' => Role.detective,
      'accomplice' => Role.accomplice,
      'bodyguard' => Role.bodyguard,
      'star_snapper' => Role.starSnapper,
      _ => Role.innocent,
    };

Snap _snap(Map<String, dynamic> j, String? Function(String?) url) => Snap(
      id: j['id'] as String,
      snapperId: j['snapper_id'] as String,
      taggedId: j['tagged_id'] as String,
      takenAt: DateTime.parse(j['taken_at'] as String),
      unclear: j['unclear'] as bool? ?? false,
      photoUrl: url(j['photo_path'] as String?),
    );

const _bucket = 'snaps';
const _jpeg = FileOptions(contentType: 'image/jpeg', cacheControl: '3600');

/// Thin wrapper over the Supabase RPCs and tables in supabase/migrations.
/// Uses package:supabase (not supabase_flutter) so bots and tests can use it
/// from plain Dart too.
class RoomRepository {
  RoomRepository(this.client);

  final SupabaseClient client;
  RealtimeChannel? _channel;

  /// Signed photo URLs by storage path, so each sync doesn't re-sign.
  final _signed = <String, ({String url, DateTime expires})>{};

  String get _uid => client.auth.currentUser!.id;

  /// Checks the saved login. With [guest] (bots and tests) it signs in
  /// anonymously when there's none or the server no longer knows it; the
  /// app passes false and sends people to the sign-in screen instead.
  Future<void> ensureSignedIn({bool guest = true}) async {
    if (client.auth.currentUser != null) {
      try {
        await client.auth.getUser();
        return;
      } on AuthException {
        try {
          await client.auth.signOut();
        } on AuthException {
          // Already invalid; nothing to sign out of.
        }
      }
    }
    if (!guest) throw const AuthException('Please sign in again.');
    await client.auth.signInAnonymously();
  }

  /// Returns the room id.
  Future<String> createRoom(String name, {required bool isMinor}) async {
    final room = await client.rpc('create_room', params: {'p_name': name, 'p_is_minor': isMinor});
    return (room as Map)['id'] as String;
  }

  /// Returns the room id.
  Future<String> joinRoom(String code, String name, {required bool isMinor}) async {
    final p = await client.rpc('join_room',
        params: {'p_code': code.toUpperCase(), 'p_name': name, 'p_is_minor': isMinor});
    return (p as Map)['room_id'] as String;
  }

  Future<void> agree(String roomId) => client.rpc('agree_to_rules', params: {'p_room': roomId});

  Future<void> advance(String roomId, {Phase? expected}) => client.rpc('advance_phase',
      params: {'p_room': roomId, 'p_expected_phase': expected?.name});

  Future<void> setPaused(String roomId, bool paused) =>
      client.rpc('set_paused', params: {'p_room': roomId, 'p_paused': paused});

  Future<void> submitAnswer(String roundId, String body) =>
      client.rpc('submit_answer', params: {'p_round': roundId, 'p_body': body});

  /// Records the snap event (server time decides order) and returns its id.
  /// Upload the photo afterwards with [uploadSnapPhoto].
  Future<String> takeSnap(String roundId, String taggedId, {bool unclear = false}) async {
    final row = await client.rpc('take_snap',
        params: {'p_round': roundId, 'p_tagged': taggedId, 'p_unclear': unclear});
    return (row as Map)['id'] as String;
  }

  Future<void> uploadSnapPhoto(String roomId, String snapId, Uint8List jpeg) async {
    final path = '$roomId/$snapId.jpg';
    await client.storage.from(_bucket).uploadBinary(path, jpeg, fileOptions: _jpeg);
    await client.rpc('set_snap_photo', params: {'p_snap': snapId, 'p_path': path});
  }

  Future<void> uploadSelfie(String roomId, String playerId, Uint8List jpeg) async {
    final path = '$roomId/selfies/$playerId.jpg';
    await client.storage.from(_bucket).uploadBinary(path, jpeg,
        fileOptions: const FileOptions(contentType: 'image/jpeg', cacheControl: '60', upsert: true));
    _signed.remove(path);
    await client.rpc('set_selfie', params: {'p_room': roomId, 'p_path': path});
  }

  Future<void> lockIn(String roundId, String targetId) =>
      client.rpc('lock_in', params: {'p_round': roundId, 'p_target': targetId});

  Future<void> vote(String roundId, String snapId) =>
      client.rpc('vote_funniest', params: {'p_round': roundId, 'p_snap': snapId});

  /// R13: deletes the file, then marks the snap removed.
  Future<void> removeMyPhoto(String roomId, String snapId) async {
    await client.storage.from(_bucket).remove(['$roomId/$snapId.jpg']);
    await client.rpc('remove_my_photo', params: {'p_snap': snapId});
  }

  Future<void> _sign(Iterable<String?> paths) async {
    final now = DateTime.now();
    final missing = paths
        .whereType<String>()
        .where((p) => !(_signed[p]?.expires.isAfter(now) ?? false))
        .toSet()
        .toList();
    if (missing.isEmpty) return;
    final results = await client.storage.from(_bucket).createSignedUrlsResult(missing, 3600);
    for (final r in results.whereType<SignedUrlSuccess>()) {
      _signed[r.path] = (url: r.signedUrl, expires: now.add(const Duration(minutes: 50)));
    }
  }

  String? _url(String? path) => path == null ? null : _signed[path]?.url;

  /// Calls [onChange] whenever players, the room or the phase change.
  void watch(String roomId, void Function() onChange) {
    _channel?.unsubscribe();
    _channel = client
        .channel('room:$roomId')
        .onBroadcast(event: 'phase', callback: (_) => onChange())
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'players',
          filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq, column: 'room_id', value: roomId),
          callback: (_) => onChange(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'rooms',
          filter:
              PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'id', value: roomId),
          callback: (_) => onChange(),
        )
        .subscribe((status, _) {
          // Fires again after the socket reconnects: catch up on anything missed.
          if (status == RealtimeSubscribeStatus.subscribed) onChange();
        });
  }

  Future<void> dispose() async => _channel?.unsubscribe();

  /// Photo bytes for export. Returns null if the photo is gone.
  Future<Uint8List?> downloadSnap(String roomId, String snapId) async {
    try {
      return await client.storage.from(_bucket).download('$roomId/$snapId.jpg');
    } on StorageException {
      return null;
    }
  }

  /// Every photo still in the album, in round order, plus the server's titles.
  /// Only for finished rooms; row-level security limits it to room members.
  Future<Album> loadAlbum(String roomId) async {
    final players = await client.from('players').select('id, is_minor').eq('room_id', roomId);
    final minors = {for (final p in players) if (p['is_minor'] == true) p['id'] as String};

    final roundRows = await client
        .from('rounds_public')
        .select()
        .eq('room_id', roomId)
        .order('number', ascending: true);
    final rounds = {for (final r in roundRows.map(RoundRow.fromJson)) r.id: r};
    if (rounds.isEmpty) return const Album(entries: [], titles: []);

    final snapRows = await client
        .from('snaps')
        .select()
        .inFilter('round_id', rounds.keys.toList())
        .eq('removed', false)
        .not('photo_path', 'is', null)
        .order('taken_at', ascending: true);
    final kept = snapRows.where((s) => !minors.contains(s['tagged_id'])).toList();
    await _sign(kept.map((s) => s['photo_path'] as String?));

    final entries = [
      for (final row in kept)
        if (rounds[row['round_id']] case final r?)
          AlbumEntry(
            snap: _snap(row, _url),
            roundNumber: r.number,
            type: r.type,
            prompt: r.prompt,
            answer: r.anonymousAnswer,
            authorId: r.authorId,
          ),
    ]..sort((a, b) => a.roundNumber.compareTo(b.roundNumber));

    final titleRows = await client.rpc('session_titles', params: {'p_room': roomId}) as List;
    final grouped = <TitleKind, List<Map<String, dynamic>>>{};
    for (final row in titleRows.cast<Map<String, dynamic>>()) {
      final kind = TitleKind.fromServer(row['title'] as String);
      if (kind != null) (grouped[kind] ??= []).add(row);
    }
    final titles = [
      for (final MapEntry(key: kind, value: rows) in grouped.entries)
        SessionTitle(
          kind,
          [for (final r in rows) r['player_id'] as String],
          snapId: rows.first['snap_id'] as String?,
          count: rows.first['count'] as int,
        ),
    ];
    return Album(entries: entries, titles: titles);
  }

  /// Reads everything this player may see. RLS decides what that is.
  Future<RoomSnapshot> load(String roomId) async {
    final room = await client.from('rooms').select().eq('id', roomId).single();
    final playerRows =
        await client.from('players').select().eq('room_id', roomId).order('joined_at', ascending: true);
    await _sign(playerRows.map((p) => p['selfie_path'] as String?));
    final players = [
      for (final p in playerRows)
        Player(
          id: p['id'] as String,
          name: p['name'] as String,
          selfieUrl: _url(p['selfie_path'] as String?),
          isHost: p['user_id'] == room['host_user_id'],
          isMinor: p['is_minor'] as bool,
        ),
    ];
    final meRow = playerRows.firstWhere((p) => p['user_id'] == _uid);
    final me = players.firstWhere((p) => p.id == meRow['id']);

    final roundRows = await client.from('rounds_public').select().eq('room_id', roomId);
    final rounds = roundRows.map(RoundRow.fromJson).toList();
    final roundNumber = room['round_number'] as int;
    final round = rounds.where((r) => r.number == roundNumber).firstOrNull;

    final totals = {for (final p in players) p.id: 0};
    final correct = <String, int>{};
    final funny = <String, int>{};
    final roundPoints = <String, int>{};
    if (rounds.isNotEmpty) {
      final scoreRows = await client
          .from('scores')
          .select()
          .inFilter('round_id', rounds.map((r) => r.id).toList());
      for (final s in scoreRows) {
        final pid = s['player_id'] as String;
        totals[pid] = (totals[pid] ?? 0) + (s['points'] as int);
        correct[pid] = (correct[pid] ?? 0) + (s['correct_guesses'] as int);
        funny[pid] = (funny[pid] ?? 0) + (s['funny_votes'] as int);
        if (round != null && s['round_id'] == round.id) roundPoints[pid] = s['points'] as int;
      }
    }

    if (round == null) {
      return RoomSnapshot(
        roomId: roomId,
        code: room['code'] as String,
        status: room['status'] as String,
        paused: room['paused'] as bool,
        hostUserId: room['host_user_id'] as String,
        players: players,
        me: me,
        iAgreed: meRow['agreed_at'] != null,
        totals: totals,
        correctGuesses: correct,
        funnyVotes: funny,
      );
    }

    final results = await Future.wait([
      client.from('roles').select().eq('round_id', round.id).eq('player_id', me.id).maybeSingle(),
      client.from('snaps').select().eq('round_id', round.id).eq('removed', false).order('taken_at', ascending: true),
      client.from('lock_ins').select().eq('round_id', round.id).eq('player_id', me.id).maybeSingle(),
      client.from('answers').select().eq('round_id', round.id).eq('player_id', me.id).maybeSingle(),
      client.from('votes').select().eq('round_id', round.id).eq('voter_id', me.id).maybeSingle(),
    ]);
    final roleRow = results[0] as Map<String, dynamic>?;
    final snapRows = (results[1] as List).cast<Map<String, dynamic>>();
    await _sign(snapRows.map((s) => s['photo_path'] as String?));
    final snaps = [for (final s in snapRows) _snap(s, _url)];
    final lockRow = results[2] as Map<String, dynamic>?;
    final answerRow = results[3] as Map<String, dynamic>?;
    final voteRow = results[4] as Map<String, dynamic>?;

    return RoomSnapshot(
      roomId: roomId,
      code: room['code'] as String,
      status: room['status'] as String,
      paused: room['paused'] as bool,
      hostUserId: room['host_user_id'] as String,
      players: players,
      me: me,
      iAgreed: meRow['agreed_at'] != null,
      round: round,
      myRole: _role(roleRow?['role'] as String?),
      iAmAuthor: roleRow?['role'] == 'author',
      roleInfo: roleRow?['info'] as String?,
      mySnaps: snaps.where((s) => s.snapperId == me.id).toList(),
      myLockIn: lockRow == null
          ? null
          : LockIn(
              playerId: me.id,
              targetId: lockRow['target_id'] as String,
              lockedAt: DateTime.parse(lockRow['locked_at'] as String),
            ),
      myAnswer: answerRow?['body'] as String?,
      myVote: voteRow?['snap_id'] as String?,
      roundSnaps: snaps,
      roundPoints: roundPoints,
      totals: totals,
      correctGuesses: correct,
      funnyVotes: funny,
    );
  }
}
