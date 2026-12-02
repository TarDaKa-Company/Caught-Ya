import 'models.dart';

/// Scoring from the PRD's "Scoring and incentives" and "Roles" tables.
///
/// Pure functions so the same rules can be ported to the server
/// (supabase/functions/score-round) and tested here.
///
/// Assumptions where the PRD is silent (flagged for the playtest):
/// * The author's own lock-in scores nothing.
/// * Round 7 doubles guessing and role points but not the funniest-snap bonus.
/// * Ties for funniest snap: every tied snap gets the bonus.
/// * Ties for most-voted in Most Likely To: every tied player is "most voted".

class RoundScore {
  RoundScore(this.points, {this.correctGuesses = const {}, this.wronglyNamed = const {}});

  final Map<String, int> points;

  /// Per player, for tie-breaks and titles.
  final Map<String, int> correctGuesses;
  final Map<String, int> wronglyNamed;
}

class WhoWroteItInput {
  const WhoWroteItInput({
    required this.playerIds,
    required this.authorId,
    required this.roles,
    required this.guesses,
    this.bodyguardProtects,
    this.doublePoints = false,
  });

  final List<String> playerIds;
  final String authorId;
  final Map<String, Role> roles;

  /// Resolved guesses (see `resolveGuess`). Players with no valid guess are absent.
  final Map<String, LockIn> guesses;
  final String? bodyguardProtects;
  final bool doublePoints;
}

RoundScore scoreWhoWroteIt(WhoWroteItInput r) {
  final pts = {for (final id in r.playerIds) id: 0};
  final correct = <String, int>{};
  final wronglyNamed = <String, int>{};
  Role roleOf(String id) => r.roles[id] ?? Role.innocent;
  String? holderOf(Role role) =>
      r.roles.entries.where((e) => e.value == role).map((e) => e.key).firstOrNull;

  final guessers = r.guesses.values.where((g) => g.playerId != r.authorId).toList();
  final right = guessers.where((g) => g.targetId == r.authorId).toList()
    ..sort((a, b) => a.lockedAt.compareTo(b.lockedAt));
  final wrong = guessers.where((g) => g.targetId != r.authorId).toList();

  final bodyguardHit = r.bodyguardProtects == r.authorId;
  final bodyguard = holderOf(Role.bodyguard);

  for (final g in right) {
    pts[g.playerId] = pts[g.playerId]! + (bodyguardHit ? 1 : 3);
    if (roleOf(g.playerId) == Role.detective) pts[g.playerId] = pts[g.playerId]! + 1;
    correct[g.playerId] = 1;
  }
  if (right.isNotEmpty) pts[right.first.playerId] = pts[right.first.playerId]! + 1;
  if (bodyguardHit && bodyguard != null) pts[bodyguard] = pts[bodyguard]! + 2;

  for (final g in wrong) {
    pts[r.authorId] = pts[r.authorId]! + 2;
    if (roleOf(g.playerId) == Role.detective) pts[g.playerId] = pts[g.playerId]! - 1;

    final named = g.targetId;
    wronglyNamed[named] = (wronglyNamed[named] ?? 0) + 1;
    if (roleOf(named) == Role.decoy) {
      pts[named] = pts[named]! + 2;
      pts[g.playerId] = pts[g.playerId]! - 1;
    } else {
      pts[named] = pts[named]! + 1;
    }
  }

  final accomplice = holderOf(Role.accomplice);
  if (accomplice != null) pts[accomplice] = pts[accomplice]! + wrong.length;

  if (r.doublePoints) pts.updateAll((_, v) => v * 2);
  return RoundScore(pts, correctGuesses: correct, wronglyNamed: wronglyNamed);
}

RoundScore scoreMostLikelyTo(List<String> playerIds, Map<String, LockIn> guesses) {
  final pts = {for (final id in playerIds) id: 0};
  final votes = <String, int>{};
  for (final g in guesses.values) {
    votes[g.targetId] = (votes[g.targetId] ?? 0) + 1;
  }
  if (votes.isEmpty) return RoundScore(pts);

  final top = votes.values.reduce((a, b) => a > b ? a : b);
  final mostVoted = votes.entries.where((e) => e.value == top).map((e) => e.key).toSet();

  for (final g in guesses.values) {
    if (mostVoted.contains(g.targetId)) pts[g.playerId] = pts[g.playerId]! + 2;
  }
  for (final id in playerIds) {
    if (!votes.containsKey(id)) pts[id] = pts[id]! + 1;
  }
  for (final id in mostVoted) {
    pts[id] = 0;
  }
  return RoundScore(pts, correctGuesses: {
    for (final g in guesses.values)
      if (mostVoted.contains(g.targetId)) g.playerId: 1,
  });
}

/// Funniest-snap vote (R10). [votes] maps voter → snap id.
/// Returns bonus points per snapper and the winning snap ids.
({Map<String, int> points, Set<String> winners}) scoreFunniest(
  Map<String, String> votes,
  Map<String, Snap> snaps,
  Map<String, Role> roles,
) {
  final tally = <String, int>{};
  votes.forEach((voter, snapId) {
    final snap = snaps[snapId];
    if (snap == null || snap.snapperId == voter) return; // no self-votes
    tally[snapId] = (tally[snapId] ?? 0) + 1;
  });
  if (tally.isEmpty) return (points: <String, int>{}, winners: <String>{});

  final top = tally.values.reduce((a, b) => a > b ? a : b);
  final winners = tally.entries.where((e) => e.value == top).map((e) => e.key).toSet();
  final pts = <String, int>{};
  for (final id in winners) {
    final snapper = snaps[id]!.snapperId;
    final bonus = roles[snapper] == Role.starSnapper ? 4 : 2;
    pts[snapper] = (pts[snapper] ?? 0) + bonus;
  }
  return (points: pts, winners: winners);
}

class Standing {
  Standing(this.playerId, this.total, this.correctGuesses, this.funnyVotes);

  final String playerId;
  final int total;
  final int correctGuesses;
  final int funnyVotes;
}

/// Winner order: total, then correct guesses, then funniest-snap votes.
/// Players still tied share the rank.
List<List<Standing>> rankStandings(List<Standing> all) {
  int cmp(Standing a, Standing b) {
    if (a.total != b.total) return b.total - a.total;
    if (a.correctGuesses != b.correctGuesses) return b.correctGuesses - a.correctGuesses;
    return b.funnyVotes - a.funnyVotes;
  }

  final sorted = [...all]..sort(cmp);
  final ranks = <List<Standing>>[];
  for (final s in sorted) {
    if (ranks.isNotEmpty && cmp(ranks.last.first, s) == 0) {
      ranks.last.add(s);
    } else {
      ranks.add([s]);
    }
  }
  return ranks;
}
