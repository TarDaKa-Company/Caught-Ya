import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase/supabase.dart' show PostgrestException;
import 'package:uuid/uuid.dart';

import '../data/account_repository.dart';
import '../data/backend.dart';
import '../data/room_repository.dart';
import '../media/photo.dart';
import 'album.dart';
import 'models.dart';
import 'prompts.dart';
import 'rules.dart' as rules;
import 'scoring.dart';
import '../app/test_mode.dart';

/// Session state for one phone.
///
/// Two modes:
/// * **Online** (Supabase keys set): the server owns phases, deadlines,
///   author picks, roles and scoring (R8). This phone sends events through
///   [RoomRepository] and re-reads the room whenever it changes.
/// * **Demo** (no keys): the same flow runs on-device against simulated
///   players, so screens can be built without a backend.
class SessionState {
  const SessionState({
    this.online = false,
    this.roomId,
    this.roundId,
    this.roomCode,
    this.me,
    this.players = const [],
    this.agreedToRules = false,
    this.started = false,
    this.paused = false,
    this.roundIndex = 0,
    this.phase = Phase.intro,
    this.deadline,
    this.prompt = '',
    this.anonymousAnswer,
    this.myAnswer,
    this.authorId,
    this.myRole = Role.innocent,
    this.roleInfo,
    this.mySnaps = const [],
    this.myLockIn,
    this.myVote,
    this.roundSnaps = const [],
    this.lastRound,
    this.totals = const {},
    this.correctGuesses = const {},
    this.funnyVotes = const {},
    this.authored = const {},
    this.finished = false,
    this.error,
    this.connectionLost = false,
  });

  final bool online;
  final String? roomId;
  final String? roundId;
  final String? roomCode;
  final Player? me;
  final List<Player> players;
  final bool agreedToRules;
  final bool started;
  final bool paused;

  final int roundIndex;
  final Phase phase;

  /// Server deadline for the current phase; null = host moves on.
  final DateTime? deadline;
  final String prompt;
  final String? anonymousAnswer;
  final String? myAnswer;
  final String? authorId;
  final Role myRole;

  /// Detective: a cleared player. Accomplice: the author.
  final String? roleInfo;

  final List<Snap> mySnaps;
  final LockIn? myLockIn;
  final String? myVote;
  final List<Snap> roundSnaps;
  final RoundScore? lastRound;

  final Map<String, int> totals;
  final Map<String, int> correctGuesses;
  final Map<String, int> funnyVotes;
  final Set<String> authored;
  final bool finished;

  /// Last server error, for a snackbar.
  final String? error;

  /// The last re-read failed (offline, server down). Cleared on the next
  /// successful read.
  final bool connectionLost;

  RoundSpec get round => sessionSchedule[roundIndex];
  bool get isHost => me?.isHost ?? false;
  bool get isAuthor => authorId != null && authorId == me?.id;
  bool get canStart => players.length >= RoomLimits.minPlayers;
  bool get canLockIn => me != null && rules.canLockIn(me!.id, mySnaps);

  Player playerById(String id) => players.firstWhere(
        (p) => p.id == id,
        orElse: () => Player(id: id, name: '?'),
      );

  SessionState copyWith({
    String? roomCode,
    Player? me,
    List<Player>? players,
    bool? agreedToRules,
    int? roundIndex,
    Phase? phase,
    String? prompt,
    String? Function()? anonymousAnswer,
    String? Function()? myAnswer,
    String? Function()? authorId,
    Role? myRole,
    List<Snap>? mySnaps,
    LockIn? Function()? myLockIn,
    List<Snap>? roundSnaps,
    RoundScore? lastRound,
    Map<String, int>? totals,
    Map<String, int>? correctGuesses,
    Map<String, int>? funnyVotes,
    Set<String>? authored,
    bool? started,
    bool? finished,
    String? Function()? error,
    bool? connectionLost,
  }) =>
      SessionState(
        online: online,
        roomId: roomId,
        roundId: roundId,
        roomCode: roomCode ?? this.roomCode,
        me: me ?? this.me,
        players: players ?? this.players,
        agreedToRules: agreedToRules ?? this.agreedToRules,
        started: started ?? this.started,
        paused: paused,
        roundIndex: roundIndex ?? this.roundIndex,
        phase: phase ?? this.phase,
        deadline: deadline,
        prompt: prompt ?? this.prompt,
        anonymousAnswer: anonymousAnswer != null ? anonymousAnswer() : this.anonymousAnswer,
        myAnswer: myAnswer != null ? myAnswer() : this.myAnswer,
        authorId: authorId != null ? authorId() : this.authorId,
        myRole: myRole ?? this.myRole,
        roleInfo: roleInfo,
        mySnaps: mySnaps ?? this.mySnaps,
        myLockIn: myLockIn != null ? myLockIn() : this.myLockIn,
        myVote: myVote,
        roundSnaps: roundSnaps ?? this.roundSnaps,
        lastRound: lastRound ?? this.lastRound,
        totals: totals ?? this.totals,
        correctGuesses: correctGuesses ?? this.correctGuesses,
        funnyVotes: funnyVotes ?? this.funnyVotes,
        authored: authored ?? this.authored,
        finished: finished ?? this.finished,
        error: error != null ? error() : this.error,
        connectionLost: connectionLost ?? this.connectionLost,
      );

  factory SessionState.fromSnapshot(RoomSnapshot s, {required bool agreed}) {
    final r = s.round;
    return SessionState(
      online: true,
      roomId: s.roomId,
      roundId: r?.id,
      roomCode: s.code,
      me: s.me,
      players: s.players,
      agreedToRules: agreed,
      started: s.status != 'lobby',
      paused: s.paused,
      roundIndex: r == null ? 0 : r.number - 1,
      phase: r?.phase ?? Phase.intro,
      deadline: r?.endsAt,
      prompt: r?.prompt ?? '',
      anonymousAnswer: r?.anonymousAnswer,
      myAnswer: s.myAnswer,
      // Author id is hidden from everyone else until the reveal.
      authorId: r?.authorId ?? (s.iAmAuthor ? s.me.id : null),
      myRole: s.myRole,
      roleInfo: s.roleInfo,
      mySnaps: s.mySnaps,
      myLockIn: s.myLockIn,
      myVote: s.myVote,
      roundSnaps: s.roundSnaps,
      lastRound: RoundScore(s.roundPoints),
      totals: s.totals,
      correctGuesses: s.correctGuesses,
      funnyVotes: s.funnyVotes,
      finished: s.status == 'finished',
    );
  }
}

final sessionProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);

/// The end-of-session album. Invalidate it after removing a photo.
final albumProvider = FutureProvider.autoDispose<Album>(
  (ref) => ref.read(sessionProvider.notifier).loadAlbum(),
);

class SessionController extends Notifier<SessionState> {
  final _rng = Random();
  final _uuid = const Uuid();
  RoomRepository? _repo;
  bool _syncing = false;

  /// Demo mode keeps each round's photos on the phone for the album.
  final _demoAlbum = <AlbumEntry>[];
  bool _resync = false;

  bool get _online => Backend.enabled;
  RoomRepository get _r => _repo ??= RoomRepository(Backend.client);

  @override
  SessionState build() {
    ref.onDispose(() {
      _stopKeepingUp();
      _repo?.dispose();
    });
    return const SessionState();
  }

  // ---- Online plumbing --------------------------------------------------

  /// Re-reads the room. Coalesces bursts of realtime events into one read.
  Future<void> _sync() async {
    final roomId = state.roomId;
    if (roomId == null) return;
    if (_syncing) {
      _resync = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _resync = false;
        final snap = await _r.load(roomId);
        state = SessionState.fromSnapshot(snap, agreed: state.agreedToRules || snap.iAgreed);
      } while (_resync);
    } catch (e) {
      // No snackbar per failure: a banner says we're reconnecting, and the
      // heartbeat keeps retrying.
      debugPrint('Caught Ya!: sync failed: $e');
      if (!state.connectionLost) state = state.copyWith(connectionLost: true);
    } finally {
      _syncing = false;
    }
  }

  /// Runs a server call, then re-reads. Server errors land in `state.error`.
  Future<void> _call(Future<void> Function() action) async {
    try {
      await action();
    } on PostgrestException catch (e) {
      state = state.copyWith(error: () => _friendly(e.message));
    }
    await _sync();
  }

  void clearError() => state = state.copyWith(error: () => null);

  String _friendly(String code) => switch (code) {
        'room_not_found' => 'No open room with that code.',
        'room_full' => 'That room is full.',
        'too_late' => 'Time’s up for that one.',
        'need_three_snaps' => 'Snap three different players first.',
        'need_four_players' => 'You need at least 4 players.',
        'accomplice_cannot_pick_author' => 'Accomplices can’t pick the author.',
        'no_self_vote' => 'You can’t vote for your own snap.',
        'paused' => 'The game is paused.',
        'game_in_progress' => 'Your group’s game already started. Catch the next one!',
        'no_profile' => 'Set up your profile first.',
        'not_in_group' => 'You’re not in that group any more.',
        _ => code,
      };

  // ---- Staying in the room (R17) ------------------------------------------

  static const _savedRoomKey = 'caught_ya.room_id';
  static const _heartbeat = Duration(seconds: 10);
  Timer? _beat;
  AppLifecycleListener? _lifecycle;

  /// Keeps this phone in step even if realtime messages are missed: a slow
  /// re-read every few seconds, and an immediate one when the app comes back
  /// to the foreground.
  void _startKeepingUp() {
    _beat?.cancel();
    _beat = Timer.periodic(_heartbeat, (_) => _sync());
    _lifecycle ??= AppLifecycleListener(onResume: _sync);
  }

  void _stopKeepingUp() {
    _beat?.cancel();
    _beat = null;
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  Future<void> _saveRoom(String? roomId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (roomId == null) {
        await prefs.remove(_savedRoomKey);
      } else {
        await prefs.setString(_savedRoomKey, roomId);
      }
    } catch (e) {
      debugPrint('Caught Ya!: could not save room: $e');
    }
  }

  /// After a reload or app restart: puts this player back in the room they
  /// were in (same guest login, which Supabase keeps). Returns the screen to
  /// open, or null if there's nothing to rejoin.
  Future<String?> restore() async {
    if (!_online) return null;
    String? roomId;
    try {
      roomId = (await SharedPreferences.getInstance()).getString(_savedRoomKey);
    } catch (_) {
      return null;
    }
    if (roomId == null) return null;
    try {
      await _r.ensureSignedIn(guest: false);
      // Throws if the room has expired or this login isn't in it.
      final snap = await _r.load(roomId);
      state = SessionState.fromSnapshot(snap, agreed: snap.iAgreed);
    } catch (e) {
      debugPrint('Caught Ya!: nothing to rejoin ($e)');
      await _saveRoom(null);
      state = const SessionState();
      return null;
    }
    _r.watch(roomId, _sync);
    _startKeepingUp();
    if (!state.agreedToRules) return '/rules';
    if (state.finished) return '/final';
    return state.started ? '/play' : '/lobby';
  }

  /// "Back home": forget the room on this phone.
  Future<void> leaveRoom() async {
    // Reset first: the router checks this as soon as the screen changes.
    state = const SessionState();
    _demoAlbum.clear();
    _stopKeepingUp();
    await _repo?.dispose();
    await _saveRoom(null);
  }

  Future<void> _enterRoom(String roomId, Uint8List? selfie) async {
    state = SessionState(online: true, roomId: roomId);
    _r.watch(roomId, _sync);
    await _saveRoom(roomId);
    _startKeepingUp();
    await _sync();
    if (selfie != null && state.me != null) {
      final jpeg = await compute(prepareForUpload, selfie);
      await _r.uploadSelfie(roomId, state.me!.id, jpeg);
      await _sync();
    }
  }

  // ---- Room -------------------------------------------------------------

  /// Throws on failure so the join screen can show it.
  /// With [groupId], starts (or joins) that group's game instead of a
  /// one-off room.
  Future<void> hostRoom(String name,
      {bool isMinor = false, Uint8List? selfie, String? groupId}) async {
    if (_online) {
      await _r.ensureSignedIn(guest: false);
      try {
        final roomId = groupId == null
            ? await _r.createRoom(name, isMinor: isMinor)
            : await AccountRepository(Backend.client)
                .startGroupGame(groupId, isMinor: isMinor);
        await _enterRoom(roomId, selfie);
      } on PostgrestException catch (e) {
        throw _friendly(e.message);
      }
      return;
    }
    final me = Player(
        id: _uuid.v4(), name: name, isHost: true, isMinor: isMinor, selfieBytes: selfie);
    state = SessionState(roomCode: _newCode(), me: me, players: [me]);
  }

  /// Throws on failure so the join screen can show it.
  Future<void> joinRoom(String code, String name,
      {bool isMinor = false, Uint8List? selfie}) async {
    if (_online) {
      await _r.ensureSignedIn(guest: false);
      try {
        await _enterRoom(await _r.joinRoom(code, name, isMinor: isMinor), selfie);
      } on PostgrestException catch (e) {
        throw _friendly(e.message);
      }
      return;
    }
    final me = Player(id: _uuid.v4(), name: name, isMinor: isMinor, selfieBytes: selfie);
    state = SessionState(roomCode: code.toUpperCase(), me: me, players: [me]);
  }

  Future<void> agreeToRules() async {
    state = state.copyWith(agreedToRules: true);
    if (_online) await _call(() => _r.agree(state.roomId!));
  }

  /// Demo only: fills the lobby so a single phone can play through.
  void addDemoPlayers() {
    if (_online) return;
    const names = ['Jordan', 'Mei', 'Priya', 'Sam', 'Alex'];
    final existing = state.players.map((p) => p.name).toSet();
    final extra = names
        .where((n) => !existing.contains(n))
        .take(RoomLimits.maxPlayers - state.players.length)
        .map((n) => Player(id: _uuid.v4(), name: n));
    state = state.copyWith(players: [...state.players, ...extra]);
  }

  Future<void> startSession() async {
    if (!state.canStart) return;
    if (_online) return _call(() => _r.advance(state.roomId!));
    _demoAlbum.clear();
    state = state.copyWith(
      started: true,
      roundIndex: 0,
      totals: {for (final p in state.players) p.id: 0},
      correctGuesses: {},
      funnyVotes: {},
      authored: {},
      finished: false,
    );
    _startRound();
  }

  Future<void> setPaused(bool paused) async {
    if (_online) await _call(() => _r.setPaused(state.roomId!, paused));
  }

  // ---- Round flow -------------------------------------------------------

  void _startRound() {
    final ids = state.players.map((p) => p.id).toList();
    final isWwi = state.round.type == RoundType.whoWroteIt;
    String? author;
    var role = Role.innocent;
    if (isWwi) {
      author = rules.pickAuthor(ids, state.authored, _rng);
      role = rules.dealRoles(ids, author, _rng)[state.me!.id] ?? Role.innocent;
    }
    final pool = isWwi ? starterQuestions : starterMostLikelyTo;
    state = state.copyWith(
      phase: Phase.intro,
      prompt: pool[_rng.nextInt(pool.length)],
      anonymousAnswer: () => null,
      myAnswer: () => null,
      authorId: () => author,
      myRole: role,
      mySnaps: [],
      myLockIn: () => null,
      roundSnaps: [],
      authored: author == null ? state.authored : {...state.authored, author},
    );
  }

  Future<void> submitAnswer(String text) async {
    if (_online) return _call(() => _r.submitAnswer(state.roundId!, text));
    state = state.copyWith(myAnswer: () => text);
  }

  /// [photo] is the raw camera JPEG. With no camera, debug builds use a
  /// labelled test image so the upload path still runs.
  Future<void> takeSnap(String taggedId, {Uint8List? photo, bool unclear = false}) async {
    final me = state.me!.id;
    if (!rules.canTag(me, taggedId, state.mySnaps)) return;
    if (state.mySnaps.length >= RoomLimits.snapsPerRound) return;
    if (photo == null && testMode) {
      photo = placeholderPhoto(state.playerById(taggedId).name, seed: taggedId.hashCode);
    }
    if (_online) {
      // The snap event goes first so a slow upload never changes the order (R8).
      String? snapId;
      await _call(() async {
        snapId = await _r.takeSnap(state.roundId!, taggedId, unclear: unclear);
      });
      if (snapId != null && photo != null) unawaited(_upload(snapId!, photo));
      return;
    }
    final snap = Snap(
      id: _uuid.v4(),
      snapperId: me,
      taggedId: taggedId,
      takenAt: DateTime.now(),
      bytes: photo,
      unclear: unclear,
    );
    state = state.copyWith(mySnaps: [...state.mySnaps, snap]);
  }

  Future<void> _upload(String snapId, Uint8List raw) async {
    try {
      final jpeg = await compute(prepareForUpload, raw);
      await _r.uploadSnapPhoto(state.roomId!, snapId, jpeg);
    } catch (e) {
      state = state.copyWith(error: () => 'Photo upload failed: $e');
    }
    await _sync();
  }

  /// R13: anyone can remove a photo of themselves, no vote needed.
  Future<void> removeMyPhoto(String snapId) async {
    if (_online) return _call(() => _r.removeMyPhoto(state.roomId!, snapId));
    _demoAlbum.removeWhere((e) => e.snap.id == snapId);
    state = state.copyWith(roundSnaps: state.roundSnaps.where((s) => s.id != snapId).toList());
  }

  // ---- Album ------------------------------------------------------------

  void _keepForAlbum() {
    final minors = {for (final p in state.players) if (p.isMinor) p.id};
    final wwi = state.round.type == RoundType.whoWroteIt;
    for (final snap in state.roundSnaps) {
      if (snap.bytes == null || minors.contains(snap.taggedId)) continue;
      _demoAlbum.add(AlbumEntry(
        snap: snap,
        roundNumber: state.round.number,
        type: state.round.type,
        prompt: state.prompt,
        answer: wwi ? state.anonymousAnswer : null,
        authorId: wwi ? state.authorId : null,
      ));
    }
  }

  /// R14: built at the end of the session from the photos still kept.
  Future<Album> loadAlbum() async {
    if (_online) return _r.loadAlbum(state.roomId!);
    return Album(entries: List.of(_demoAlbum), titles: const []);
  }

  /// Full-size photo for export.
  Future<Uint8List?> photoBytes(Snap snap) async =>
      snap.bytes ?? (_online ? await _r.downloadSnap(state.roomId!, snap.id) : null);

  /// Demo only. Online snaps are server events and can't be taken back.
  void retakeSnap(String snapId) {
    if (_online) return;
    state = state.copyWith(
      mySnaps: state.mySnaps.where((s) => s.id != snapId).toList(),
      myLockIn: () => null,
    );
  }

  Future<void> lockIn(String targetId) async {
    if (!state.canLockIn) return;
    if (_online) return _call(() => _r.lockIn(state.roundId!, targetId));
    state = state.copyWith(
      myLockIn: () =>
          LockIn(playerId: state.me!.id, targetId: targetId, lockedAt: DateTime.now()),
    );
  }

  /// Host moves the room on (online), or the demo moves itself on.
  Future<void> advance() async {
    if (_online) return _call(() => _r.advance(state.roomId!, expected: state.phase));
    final isWwi = state.round.type == RoundType.whoWroteIt;
    switch (state.phase) {
      case Phase.intro:
        state = state.copyWith(phase: isWwi ? Phase.answer : Phase.hunt);
      case Phase.answer:
        state = state.copyWith(
          phase: Phase.hunt,
          anonymousAnswer: () => rules.cleanAnswer(
            state.authorId == state.me!.id && state.myAnswer != null
                ? state.myAnswer!
                : 'I can whistle with my mouth closed',
          ),
        );
      case Phase.hunt:
        _scoreRound();
        state = state.copyWith(phase: Phase.reveal);
      case Phase.reveal:
        state = state.copyWith(phase: Phase.vote);
      case Phase.vote:
        _keepForAlbum();
        state = state.copyWith(phase: Phase.scoreboard);
      case Phase.scoreboard:
        if (state.roundIndex + 1 >= sessionSchedule.length) {
          state = state.copyWith(finished: true);
        } else {
          state = state.copyWith(roundIndex: state.roundIndex + 1);
          _startRound();
        }
    }
  }

  /// Any phone whose countdown hits zero nudges the server. The expected
  /// phase makes duplicate nudges harmless.
  Future<void> deadlinePassed(Phase phase) async {
    if (!_online || state.phase != phase) return;
    try {
      await _r.advance(state.roomId!, expected: phase);
    } on PostgrestException {
      // Another phone got there first, or the server clock is a beat behind.
    }
    await _sync();
  }

  /// Funniest-snap vote. In demo mode other votes are simulated.
  Future<void> voteFunniest(String snapId) async {
    if (_online) return _call(() => _r.vote(state.roundId!, snapId));
    final snaps = {for (final s in state.roundSnaps) s.id: s};
    final votes = <String, String>{state.me!.id: snapId};
    for (final p in state.players.where((p) => p.id != state.me!.id)) {
      final options = state.roundSnaps.where((s) => s.snapperId != p.id).toList();
      if (options.isNotEmpty) votes[p.id] = options[_rng.nextInt(options.length)].id;
    }
    final result = scoreFunniest(votes, snaps, {});
    final totals = {...state.totals};
    final funny = {...state.funnyVotes};
    final roundPts = {...?state.lastRound?.points};
    result.points.forEach((id, pts) {
      totals[id] = (totals[id] ?? 0) + pts;
      funny[id] = (funny[id] ?? 0) + 1;
      roundPts[id] = (roundPts[id] ?? 0) + pts;
    });
    state = state.copyWith(
      totals: totals,
      funnyVotes: funny,
      lastRound: RoundScore(
        roundPts,
        correctGuesses: state.lastRound?.correctGuesses ?? const {},
        wronglyNamed: state.lastRound?.wronglyNamed ?? const {},
      ),
    );
    await advance();
  }

  void _scoreRound() {
    final ids = state.players.map((p) => p.id).toList();
    final guesses = <String, LockIn>{};
    final allSnaps = <Snap>[...state.mySnaps];

    final myGuess = rules.resolveGuess(state.me!.id, state.mySnaps, state.myLockIn);
    if (myGuess != null) {
      guesses[state.me!.id] = LockIn(
        playerId: state.me!.id,
        targetId: myGuess,
        lockedAt: state.myLockIn?.lockedAt ?? DateTime.now(),
      );
    }
    // Demo: other players snap and guess at random.
    for (final p in state.players.where((p) => p.id != state.me!.id)) {
      final targets = ids.where((id) => id != p.id).toList()..shuffle(_rng);
      for (final t in targets.take(3)) {
        allSnaps.add(Snap(id: _uuid.v4(), snapperId: p.id, taggedId: t, takenAt: DateTime.now()));
      }
      guesses[p.id] = LockIn(
        playerId: p.id,
        targetId: targets.first,
        lockedAt: DateTime.now().add(Duration(milliseconds: _rng.nextInt(5000))),
      );
    }

    final score = state.round.type == RoundType.whoWroteIt
        ? scoreWhoWroteIt(WhoWroteItInput(
            playerIds: ids,
            authorId: state.authorId!,
            roles: {state.me!.id: state.myRole},
            guesses: guesses,
            doublePoints: state.round.doublePoints,
          ))
        : scoreMostLikelyTo(ids, guesses);

    final totals = {...state.totals};
    score.points.forEach((id, pts) => totals[id] = (totals[id] ?? 0) + pts);
    final correct = {...state.correctGuesses};
    score.correctGuesses.forEach((id, n) => correct[id] = (correct[id] ?? 0) + n);

    state = state.copyWith(
      roundSnaps: allSnaps,
      lastRound: score,
      totals: totals,
      correctGuesses: correct,
    );
  }

  String _newCode() {
    const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(5, (_) => letters[_rng.nextInt(letters.length)]).join();
  }
}
