/// Core game data. Mirrors the tables in supabase/migrations.
library;

import 'dart:typed_data';

enum RoundType { whoWroteIt, mostLikelyTo }

/// Phases of one round (PRD "Core loop"). `answer` is Who Wrote It only.
enum Phase { intro, answer, hunt, reveal, vote, scoreboard }

enum Role { innocent, decoy, detective, accomplice, bodyguard, starSnapper }

class Player {
  const Player({
    required this.id,
    required this.name,
    this.selfieUrl,
    this.selfieBytes,
    this.isHost = false,
    this.isMinor = false,
  });

  final String id;
  final String name;
  final String? selfieUrl;

  /// Demo mode only: the selfie never leaves the phone.
  final Uint8List? selfieBytes;
  final bool isHost;

  /// 16 or 17. Their photos are never saved or exported (R27).
  final bool isMinor;
}

class Snap {
  const Snap({
    required this.id,
    required this.snapperId,
    required this.taggedId,
    required this.takenAt,
    this.unclear = false,
    this.bytes,
    this.photoUrl,
  });

  final String id;
  final String snapperId;
  final String taggedId;
  final DateTime takenAt;

  /// Face hint found no face (R22). The room check decides.
  final bool unclear;

  /// Demo mode only: the photo kept on the phone.
  final Uint8List? bytes;

  /// Signed URL of the uploaded photo; null until uploaded, or if removed.
  final String? photoUrl;
}

/// A player's private pick of one of their three snaps.
/// `lockedAt` is server time; changing a lock-in resets it.
class LockIn {
  const LockIn({required this.playerId, required this.targetId, required this.lockedAt});

  final String playerId;
  final String targetId;
  final DateTime lockedAt;
}

class RoundSpec {
  const RoundSpec(this.number, this.type, this.duration, {this.doublePoints = false});

  final int number;
  final RoundType type;
  final Duration duration;
  final bool doublePoints;
}

/// The seven-round session from the PRD.
const sessionSchedule = <RoundSpec>[
  RoundSpec(1, RoundType.whoWroteIt, Duration(minutes: 3)),
  RoundSpec(2, RoundType.mostLikelyTo, Duration(minutes: 1)),
  RoundSpec(3, RoundType.whoWroteIt, Duration(minutes: 3)),
  RoundSpec(4, RoundType.mostLikelyTo, Duration(minutes: 1)),
  RoundSpec(5, RoundType.whoWroteIt, Duration(minutes: 3)),
  RoundSpec(6, RoundType.mostLikelyTo, Duration(minutes: 1)),
  RoundSpec(7, RoundType.whoWroteIt, Duration(minutes: 3), doublePoints: true),
];

abstract final class Timers {
  static const answer = Duration(seconds: 45);
  static const whoWroteItHunt = Duration(seconds: 90);
  static const mostLikelyToHunt = Duration(seconds: 30);
}

abstract final class RoomLimits {
  static const minPlayers = 4;
  static const maxPlayers = 10;
  static const snapsPerRound = 3;
}
