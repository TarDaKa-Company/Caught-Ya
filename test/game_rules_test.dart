import 'dart:math';

import 'package:caught_ya/game/models.dart';
import 'package:caught_ya/game/rules.dart';
import 'package:caught_ya/game/scoring.dart';
import 'package:flutter_test/flutter_test.dart';

final t0 = DateTime(2026, 11, 19, 20);
Snap snap(String by, String of, int sec) =>
    Snap(id: '$by-$of', snapperId: by, taggedId: of, takenAt: t0.add(Duration(seconds: sec)));
LockIn lock(String by, String of, [int sec = 0]) =>
    LockIn(playerId: by, targetId: of, lockedAt: t0.add(Duration(seconds: sec)));

void main() {
  const ids = ['a', 'b', 'c', 'd', 'e', 'f'];

  group('snap rule', () {
    test('lock-in needs three snaps of three different players', () {
      expect(canLockIn('a', [snap('a', 'b', 1), snap('a', 'c', 2)]), isFalse);
      expect(canLockIn('a', [snap('a', 'b', 1), snap('a', 'b', 2), snap('a', 'c', 3)]), isFalse);
      expect(canLockIn('a', [snap('a', 'b', 1), snap('a', 'c', 2), snap('a', 'd', 3)]), isTrue);
    });

    test('cannot tag yourself or the same player twice', () {
      final mine = [snap('a', 'b', 1)];
      expect(canTag('a', 'a', mine), isFalse);
      expect(canTag('a', 'b', mine), isFalse);
      expect(canTag('a', 'c', mine), isTrue);
    });

    test('no three snaps → no guess; no pick → last snap counts', () {
      expect(resolveGuess('a', [snap('a', 'b', 1)], null), isNull);
      final three = [snap('a', 'b', 1), snap('a', 'd', 3), snap('a', 'c', 2)];
      expect(resolveGuess('a', three, null), 'd');
      expect(resolveGuess('a', three, lock('a', 'b')), 'b');
    });
  });

  group('roles and authors', () {
    test('roles unlock by player count', () {
      expect(rolesForPlayerCount(4), [Role.decoy]);
      expect(rolesForPlayerCount(8).length, 5);
    });

    test('author never gets a role and every non-author is dealt one', () {
      final roles = dealRoles(ids, 'a', Random(1));
      expect(roles.containsKey('a'), isFalse);
      expect(roles.length, 5);
      expect(roles.values.where((r) => r != Role.innocent).length, 3);
    });

    test('author rotation picks everyone once before repeating', () {
      final rng = Random(3);
      final seen = <String>{};
      for (var i = 0; i < ids.length; i++) {
        seen.add(pickAuthor(ids, seen, rng));
      }
      expect(seen, ids.toSet());
    });

    test('answer clean-up hides style', () {
      expect(cleanAnswer('  I Can   Whistle!!! '), 'i can whistle');
    });
  });

  group('Who Wrote It scoring', () {
    test('base case: correct, first bonus, author and innocents', () {
      final r = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids,
        authorId: 'a',
        roles: const {},
        guesses: {
          'b': lock('b', 'a', 5),
          'c': lock('c', 'a', 2), // first correct
          'd': lock('d', 'e'),
          'e': lock('e', 'd'),
        },
      ));
      expect(r.points['c'], 4); // 3 + first bonus
      expect(r.points['b'], 3);
      expect(r.points['a'], 4); // two wrong guesses × 2
      expect(r.points['d'], 1); // named once
      expect(r.points['e'], 1);
      expect(r.points['f'], 0);
    });

    test('decoy +2 per lock-in and guesser loses 1', () {
      final r = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids,
        authorId: 'a',
        roles: const {'d': Role.decoy},
        guesses: {'b': lock('b', 'd'), 'c': lock('c', 'd')},
      ));
      expect(r.points['d'], 4);
      expect(r.points['b'], -1);
      expect(r.points['a'], 4);
    });

    test('detective +1 when right, −1 when wrong', () {
      final right = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids, authorId: 'a', roles: const {'b': Role.detective},
        guesses: {'b': lock('b', 'a')},
      ));
      expect(right.points['b'], 5); // 3 + 1 first + 1 detective
      final wrong = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids, authorId: 'a', roles: const {'b': Role.detective},
        guesses: {'b': lock('b', 'c')},
      ));
      expect(wrong.points['b'], -1);
    });

    test('accomplice gets +1 per wrong guess', () {
      final r = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids, authorId: 'a', roles: const {'f': Role.accomplice},
        guesses: {'b': lock('b', 'c'), 'c': lock('c', 'd')},
      ));
      expect(r.points['f'], 2);
    });

    test('bodyguard protecting the author cuts correct guesses to +1', () {
      final r = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids, authorId: 'a', roles: const {'e': Role.bodyguard},
        bodyguardProtects: 'a',
        guesses: {'b': lock('b', 'a')},
      ));
      expect(r.points['b'], 2); // 1 + first bonus
      expect(r.points['e'], 2);
    });

    test('round 7 doubles everything', () {
      final r = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids, authorId: 'a', roles: const {},
        guesses: {'b': lock('b', 'a')}, doublePoints: true,
      ));
      expect(r.points['b'], 8);
    });

    test('the author’s own lock-in scores nothing', () {
      final r = scoreWhoWroteIt(WhoWroteItInput(
        playerIds: ids, authorId: 'a', roles: const {},
        guesses: {'a': lock('a', 'b')},
      ));
      expect(r.points.values.every((p) => p == 0), isTrue);
    });
  });

  group('Most Likely To scoring', () {
    test('majority +2, unvoted +1, most voted 0', () {
      final r = scoreMostLikelyTo(['a', 'b', 'c', 'd'], {
        'a': lock('a', 'b'),
        'c': lock('c', 'b'),
        'd': lock('d', 'a'),
        'b': lock('b', 'a'),
      });
      // b and a tie at 2 votes: both most voted, so both score 0.
      expect(r.points['a'], 0);
      expect(r.points['b'], 0);
      expect(r.points['c'], 3); // majority + not voted
      expect(r.points['d'], 3);
    });
  });

  group('funniest snap and winner', () {
    test('no self votes, star snapper gets +4', () {
      final snaps = {'s1': snap('a', 'b', 1), 's2': snap('b', 'c', 1)};
      final r = scoreFunniest(
        {'a': 's1', 'b': 's1', 'c': 's1'},
        {'s1': snaps['s1']!, 's2': snaps['s2']!},
        const {'a': Role.starSnapper},
      );
      expect(r.winners, {'s1'});
      expect(r.points['a'], 4);
    });

    test('tie-breaks: correct guesses, then funny votes, then shared', () {
      final ranks = rankStandings([
        Standing('a', 10, 1, 0),
        Standing('b', 10, 2, 0),
        Standing('c', 9, 5, 5),
        Standing('d', 10, 2, 0),
      ]);
      expect(ranks.first.map((s) => s.playerId).toSet(), {'b', 'd'});
      expect(ranks[1].single.playerId, 'a');
    });
  });
}
