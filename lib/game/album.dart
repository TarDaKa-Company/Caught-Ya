import 'models.dart';

/// Session titles shown on the album cover (PRD "Titles").
enum TitleKind {
  champion('Champion', 'Winner of the session'),
  ghost('Ghost', 'Snapped the fewest times'),
  fallGuy('Fall Guy', 'Wrongly snapped the most'),
  mastermind('Mastermind', 'Author who fooled the most players'),
  photoOfTheNight('Photo of the Night', 'Snap with the most votes');

  const TitleKind(this.label, this.description);
  final String label;
  final String description;

  static TitleKind? fromServer(String s) => switch (s) {
        'ghost' => ghost,
        'fall_guy' => fallGuy,
        'mastermind' => mastermind,
        'photo_of_the_night' => photoOfTheNight,
        _ => null,
      };
}

class SessionTitle {
  const SessionTitle(this.kind, this.playerIds, {this.snapId, this.count = 0});

  final TitleKind kind;

  /// Ties share a title.
  final List<String> playerIds;

  /// Photo of the Night only.
  final String? snapId;
  final int count;
}

/// One photo in the album, with the round it came from (R14: each snap is
/// shown with its prompt, the answer, and who took it).
class AlbumEntry {
  const AlbumEntry({
    required this.snap,
    required this.roundNumber,
    required this.type,
    required this.prompt,
    this.answer,
    this.authorId,
  });

  final Snap snap;
  final int roundNumber;
  final RoundType type;
  final String prompt;

  /// Who Wrote It only: the anonymous answer and who wrote it.
  final String? answer;
  final String? authorId;
}

class Album {
  const Album({required this.entries, required this.titles});

  /// In round order. Never contains removed photos or photos of 16/17-year-olds.
  final List<AlbumEntry> entries;
  final List<SessionTitle> titles;

  bool get isEmpty => entries.isEmpty;

  SessionTitle? title(TitleKind kind) => titles.where((t) => t.kind == kind).firstOrNull;

  List<AlbumEntry> photosOf(String playerId) =>
      entries.where((e) => e.snap.taggedId == playerId).toList();
}
