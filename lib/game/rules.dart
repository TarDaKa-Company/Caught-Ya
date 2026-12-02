import 'dart:math';

import 'models.dart';

/// The snap rule (R7, R25): three snaps of three different players,
/// none of them yourself, before lock-in unlocks.
bool canLockIn(String playerId, List<Snap> mySnaps) {
  final tagged = mySnaps.map((s) => s.taggedId).toSet();
  return mySnaps.length >= RoomLimits.snapsPerRound &&
      tagged.length >= RoomLimits.snapsPerRound &&
      !tagged.contains(playerId);
}

/// Whether [taggedId] may be the next tag for this player's snap.
bool canTag(String playerId, String taggedId, List<Snap> mySnaps) =>
    taggedId != playerId && !mySnaps.any((s) => s.taggedId == taggedId);

/// Resolves the guess at the deadline: no three snaps → no guess;
/// three snaps but no pick → the last snap counts.
String? resolveGuess(String playerId, List<Snap> mySnaps, LockIn? lockIn) {
  if (!canLockIn(playerId, mySnaps)) return null;
  if (lockIn != null) return lockIn.targetId;
  final sorted = [...mySnaps]..sort((a, b) => a.takenAt.compareTo(b.takenAt));
  return sorted.last.taggedId;
}

/// Roles unlocked by room size (PRD "Roles").
List<Role> rolesForPlayerCount(int players) => [
      if (players >= 4) Role.decoy,
      if (players >= 5) Role.detective,
      if (players >= 6) Role.accomplice,
      if (players >= 7) Role.bodyguard,
      if (players >= 8) Role.starSnapper,
    ];

/// Secretly deals roles to non-authors; everyone else is Innocent.
Map<String, Role> dealRoles(List<String> playerIds, String authorId, Random rng) {
  final others = playerIds.where((id) => id != authorId).toList()..shuffle(rng);
  final roles = rolesForPlayerCount(playerIds.length);
  return {
    for (var i = 0; i < others.length; i++)
      others[i]: i < roles.length ? roles[i] : Role.innocent,
  };
}

/// Author rotation (R15): nobody is picked twice until everyone has been.
String pickAuthor(List<String> playerIds, Set<String> alreadyAuthored, Random rng) {
  var pool = playerIds.where((id) => !alreadyAuthored.contains(id)).toList();
  if (pool.isEmpty) pool = [...playerIds];
  return pool[rng.nextInt(pool.length)];
}

/// R18: light clean-up so writing style gives less away.
String cleanAnswer(String raw) => raw
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'[!?.]+$'), '');
