// End-to-end test against a running Supabase (local or hosted):
//
//   SUPABASE_URL=http://127.0.0.1:54321 SUPABASE_PUBLISHABLE_KEY=... flutter test test/backend_test.dart
//
// Skipped when the variables are not set.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:caught_ya/data/account_repository.dart';
import 'package:caught_ya/data/room_repository.dart';
import 'package:caught_ya/game/album.dart';
import 'package:caught_ya/game/models.dart';
import 'package:caught_ya/game/scoring.dart';
import 'package:caught_ya/media/photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase/supabase.dart';

final _url = Platform.environment['SUPABASE_URL'] ?? '';
final _key = Platform.environment['SUPABASE_PUBLISHABLE_KEY'] ?? '';
final _secretKey = Platform.environment['SUPABASE_SECRET_KEY'] ?? '';
final _cleanupSecret = Platform.environment['CLEANUP_SECRET'] ?? '';

/// Runs the cleanup-photos Edge Function the way pg_cron does.
Future<Map<String, dynamic>> _runCleanup() async {
  final http = HttpClient();
  try {
    final req = await http.postUrl(Uri.parse('$_url/functions/v1/cleanup-photos'));
    req.headers.set('x-cleanup-secret', _cleanupSecret);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    expect(res.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, dynamic>;
  } finally {
    http.close();
  }
}

Future<RoomRepository> _guest() async {
  final repo = RoomRepository(SupabaseClient(_url, _key,
      authOptions: const AuthClientOptions(autoRefreshToken: false)));
  await repo.ensureSignedIn();
  return repo;
}

Role _role(String s) => switch (s) {
      'decoy' => Role.decoy,
      'detective' => Role.detective,
      'accomplice' => Role.accomplice,
      'bodyguard' => Role.bodyguard,
      'star_snapper' => Role.starSnapper,
      _ => Role.innocent,
    };

void main() {
  final skip = _url.isEmpty || _key.isEmpty ? 'SUPABASE_URL / SUPABASE_PUBLISHABLE_KEY not set' : null;

  test('a Who Wrote It and a Most Likely To round score like the Dart engine', () async {
    final names = ['Host', 'Bea', 'Cal', 'Dee', 'Eli'];
    final repos = [for (final _ in names) await _guest()];
    final host = repos.first;

    final roomId = await host.createRoom(names.first, isMinor: false);
    final code = (await host.load(roomId)).code;
    for (var i = 1; i < repos.length; i++) {
      expect(await repos[i].joinRoom(code, names[i], isMinor: false), roomId);
    }
    for (final r in repos) {
      await r.agree(roomId);
    }

    // Non-hosts cannot start; host can.
    await expectLater(repos[1].advance(roomId), throwsA(isA<PostgrestException>()));
    await host.advance(roomId);

    var snap = await host.load(roomId);
    expect(snap.status, 'playing');
    expect(snap.round!.number, 1);
    expect(snap.round!.type, RoundType.whoWroteIt);
    expect(snap.round!.phase, Phase.intro);

    // intro → answer
    await host.advance(roomId, expected: Phase.intro);
    // A duplicate nudge for the old phase is a no-op.
    await host.advance(roomId, expected: Phase.intro);
    snap = await host.load(roomId);
    expect(snap.round!.phase, Phase.answer);
    final round1 = snap.round!.id;

    for (var i = 0; i < repos.length; i++) {
      await repos[i].submitAnswer(round1, '  My ANSWER number $i!!  ');
    }
    // answer → hunt: author picked, roles dealt.
    await host.advance(roomId, expected: Phase.answer);

    final views = [for (final r in repos) await r.load(roomId)];
    final ids = [for (final v in views) v.me.id];
    expect(views.first.round!.phase, Phase.hunt);
    expect(views.first.round!.anonymousAnswer, matches(RegExp(r'^my answer number \d$')));
    // Author is secret during the hunt.
    expect(views.every((v) => v.round!.authorId == null), isTrue);
    // 5 players: Decoy and Detective dealt to non-authors; author has no role row.
    final dealt = views.map((v) => v.myRole).where((r) => r != Role.innocent).toList();
    expect(dealt..sort((a, b) => a.index - b.index), [Role.decoy, Role.detective]);

    // Lock-in is refused before three snaps.
    await expectLater(repos[1].lockIn(round1, ids[0]), throwsA(isA<PostgrestException>()));

    // Everyone snaps the next three players (wrapping) and locks in the first.
    for (var i = 0; i < repos.length; i++) {
      final targets = [for (var k = 1; k <= 3; k++) ids[(i + k) % ids.length]];
      for (final t in targets) {
        await repos[i].takeSnap(round1, t);
      }
      await repos[i].lockIn(round1, targets.first);
    }
    // A fourth snap is refused.
    await expectLater(repos[0].takeSnap(round1, ids[4]), throwsA(isA<PostgrestException>()));

    // Secrets stay private during the hunt.
    final bea = await repos[1].load(roomId);
    expect(bea.roundSnaps.every((s) => s.snapperId == ids[1]), isTrue);

    // Exactly one player is told privately that they are the author.
    final authors = [for (final v in views) if (v.iAmAuthor) v.me.id];
    expect(authors.length, 1);

    // hunt → reveal: server scores.
    await host.advance(roomId, expected: Phase.hunt);
    snap = await host.load(roomId);
    expect(snap.round!.phase, Phase.reveal);
    final author = snap.round!.authorId!;
    expect(author, authors.single);
    expect(snap.roundSnaps.length, 15);

    // Rebuild the same inputs and score them with the Dart engine.
    final client = host.client;
    final roleRows = await client.from('roles').select().eq('round_id', round1);
    final lockRows = await client.from('lock_ins').select().eq('round_id', round1);
    final expected = scoreWhoWroteIt(WhoWroteItInput(
      playerIds: ids,
      authorId: author,
      roles: {for (final r in roleRows) r['player_id'] as String: _role(r['role'] as String)},
      guesses: {
        for (final l in lockRows)
          l['player_id'] as String: LockIn(
            playerId: l['player_id'] as String,
            targetId: l['target_id'] as String,
            lockedAt: DateTime.parse(l['locked_at'] as String),
          ),
      },
    ));
    expect(snap.roundPoints, expected.points);

    // reveal → vote. Everyone votes for the first snap they did not take.
    await host.advance(roomId, expected: Phase.reveal);
    final snaps = snap.roundSnaps;
    await expectLater(
      repos[0].vote(round1, snaps.firstWhere((s) => s.snapperId == ids[0]).id),
      throwsA(isA<PostgrestException>()),
    );
    final favourite = snaps.firstWhere((s) => s.snapperId == ids[1]);
    for (var i = 0; i < repos.length; i++) {
      final pick = i == 1 ? snaps.firstWhere((s) => s.snapperId == ids[2]) : favourite;
      await repos[i].vote(round1, pick.id);
    }
    await host.advance(roomId, expected: Phase.vote);
    snap = await host.load(roomId);
    expect(snap.round!.phase, Phase.scoreboard);
    final bonus = favourite.snapperId == ids[1] ? 2 : 0;
    expect(snap.roundPoints[ids[1]], expected.points[ids[1]]! + bonus);
    expect(snap.funnyVotes[ids[1]], 1);

    // scoreboard → round 2 (Most Likely To)
    await host.advance(roomId, expected: Phase.scoreboard);
    snap = await host.load(roomId);
    expect(snap.round!.number, 2);
    expect(snap.round!.type, RoundType.mostLikelyTo);
    await host.advance(roomId, expected: Phase.intro);
    snap = await host.load(roomId);
    expect(snap.round!.phase, Phase.hunt);
    final round2 = snap.round!.id;

    // Everyone snaps three others; most lock in Cal (index 2).
    for (var i = 0; i < repos.length; i++) {
      final others = [for (final id in ids) if (id != ids[i]) id];
      final chosen = i == 2 ? others.take(3).toList() : [ids[2], ...others.where((o) => o != ids[2]).take(2)];
      for (final t in chosen) {
        await repos[i].takeSnap(round2, t);
      }
      await repos[i].lockIn(round2, chosen.first);
    }
    await host.advance(roomId, expected: Phase.hunt);
    snap = await host.load(roomId);

    final lock2 = await client.from('lock_ins').select().eq('round_id', round2);
    final expected2 = scoreMostLikelyTo(ids, {
      for (final l in lock2)
        l['player_id'] as String: LockIn(
          playerId: l['player_id'] as String,
          targetId: l['target_id'] as String,
          lockedAt: DateTime.parse(l['locked_at'] as String),
        ),
    });
    expect(snap.roundPoints, expected2.points);
    expect(snap.roundPoints[ids[2]], 0); // most voted

    // Non-host can't push the room on before the deadline.
    await expectLater(repos[3].advance(roomId), throwsA(isA<PostgrestException>()));

    for (final r in repos) {
      await r.dispose();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('photos: private until the reveal, removable by the person in them', () async {
    final repos = [for (var i = 0; i < 4; i++) await _guest()];
    final [a, b, c, d] = repos;
    final roomId = await a.createRoom('Ana', isMinor: false);
    final code = (await a.load(roomId)).code;
    for (final (i, r) in [b, c, d].indexed) {
      await r.joinRoom(code, 'P$i', isMinor: false);
    }
    final ids = [for (final r in repos) (await r.load(roomId)).me.id];

    // Selfies: each player can set only their own, and everyone sees them.
    for (var i = 0; i < 4; i++) {
      await repos[i].uploadSelfie(roomId, ids[i], placeholderPhoto('p$i', width: 64, height: 64));
    }
    await expectLater(
      b.uploadSelfie(roomId, ids[0], placeholderPhoto('x', width: 64, height: 64)),
      throwsA(anything),
    );
    expect((await d.load(roomId)).players.every((p) => p.selfieUrl != null), isTrue);

    // Get to the hunt.
    await a.advance(roomId);
    await a.advance(roomId, expected: Phase.intro);
    final round = (await a.load(roomId)).round!.id;
    for (final r in repos) {
      await r.submitAnswer(round, 'x');
    }
    await a.advance(roomId, expected: Phase.answer);

    // A snaps B and uploads the photo.
    final snapId = await a.takeSnap(round, ids[1]);
    final path = '$roomId/$snapId.jpg';
    await expectLater(
      c.uploadSnapPhoto(roomId, snapId, placeholderPhoto('fake')),
      throwsA(anything),
      reason: 'cannot upload to someone else’s snap',
    );
    await a.uploadSnapPhoto(roomId, snapId, placeholderPhoto('B by A'));
    expect((await a.load(roomId)).mySnaps.single.photoUrl, isNotNull);

    // During the hunt nobody else can see it.
    await expectLater(b.client.storage.from('snaps').download(path), throwsA(anything));
    expect((await b.load(roomId)).roundSnaps, isEmpty);

    // After the reveal the room can.
    await a.advance(roomId, expected: Phase.hunt);
    expect((await c.load(roomId)).roundSnaps.single.photoUrl, isNotNull);
    expect(await c.client.storage.from('snaps').download(path), isNotEmpty);

    // C is not in it, so C cannot remove it.
    await c.removeMyPhoto(roomId, snapId);
    expect(await d.client.storage.from('snaps').download(path), isNotEmpty);
    expect((await d.load(roomId)).roundSnaps, hasLength(1));

    // B is in it and can.
    await b.removeMyPhoto(roomId, snapId);
    expect((await d.load(roomId)).roundSnaps, isEmpty);
    await expectLater(d.client.storage.from('snaps').download(path), throwsA(anything));

    for (final r in repos) {
      await r.dispose();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('cleanup: minors’ photos go at session end, everything 24 h later', () async {
    final admin = SupabaseClient(_url, _secretKey);
    Future<Set<String>> files(String roomId) async {
      final top = await admin.storage.from('snaps').list(path: roomId);
      final selfies = await admin.storage.from('snaps').list(path: '$roomId/selfies');
      return {
        for (final f in top) if (f.name.endsWith('.jpg')) '$roomId/${f.name}',
        for (final f in selfies) '$roomId/selfies/${f.name}',
      };
    }

    final repos = [for (var i = 0; i < 4; i++) await _guest()];
    final [a, b, c, d] = repos; // d is 16 or 17
    final roomId = await a.createRoom('Ana', isMinor: false);
    final code = (await a.load(roomId)).code;
    await b.joinRoom(code, 'Ben', isMinor: false);
    await c.joinRoom(code, 'Cy', isMinor: false);
    await d.joinRoom(code, 'Dee', isMinor: true);
    final ids = [for (final r in repos) (await r.load(roomId)).me.id];
    for (var i = 0; i < 4; i++) {
      await repos[i].uploadSelfie(roomId, ids[i], placeholderPhoto('p$i', width: 64, height: 64));
    }

    await a.advance(roomId);
    await a.advance(roomId, expected: Phase.intro);
    await a.advance(roomId, expected: Phase.answer);
    final round = (await a.load(roomId)).round!.id;
    Future<String> snap(RoomRepository r, int tagged) async {
      final id = await r.takeSnap(round, ids[tagged]);
      await r.uploadSnapPhoto(roomId, id, placeholderPhoto('t$tagged', width: 64, height: 64));
      return '$roomId/$id.jpg';
    }

    final adultSnap = await snap(a, 1);
    final minorSnap1 = await snap(a, 3);
    final minorSnap2 = await snap(b, 3);
    final adultSelfie = '$roomId/selfies/${ids[0]}.jpg';
    final minorSelfie = '$roomId/selfies/${ids[3]}.jpg';
    expect(await files(roomId), containsAll([adultSnap, minorSnap1, minorSnap2, minorSelfie]));

    // Nothing is deleted while the session runs.
    await _runCleanup();
    expect(await files(roomId), hasLength(7));

    // Host skips through to the end of round 7.
    for (var i = 0; i < 60 && (await a.load(roomId)).status != 'finished'; i++) {
      await a.advance(roomId);
    }
    expect((await a.load(roomId)).status, 'finished');

    // Session end kicks the cleanup by itself (pg_net → Edge Function):
    // minors' selfie and snaps go within seconds; adults' stay.
    var left = await files(roomId);
    for (var i = 0; i < 20 && left.length > 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      left = await files(roomId);
    }
    expect(left, isNot(anyOf(contains(minorSnap1), contains(minorSnap2), contains(minorSelfie))));
    expect(left, containsAll([adultSnap, adultSelfie]));
    expect(left, hasLength(4)); // 3 adult selfies + 1 adult snap
    // A scheduled run now finds nothing more to delete in this room.
    expect((await _runCleanup())['total'], 0);

    // 24 hours later everything goes, then the room rows.
    await admin
        .from('rooms')
        .update({'ended_at': DateTime.now().toUtc().subtract(const Duration(hours: 25)).toIso8601String()})
        .eq('id', roomId);
    final later = await _runCleanup();
    expect(later['deleted'], containsPair('expired', 4));
    expect(later['rooms_deleted'], greaterThanOrEqualTo(1));
    expect(await files(roomId), isEmpty);
    expect(await admin.from('rooms').select().eq('id', roomId), isEmpty);

    for (final r in repos) {
      await r.dispose();
    }
  },
      skip: skip ?? (_secretKey.isEmpty || _cleanupSecret.isEmpty
          ? 'SUPABASE_SECRET_KEY / CLEANUP_SECRET not set'
          : null),
      timeout: const Timeout(Duration(minutes: 3)));

  test('album: kept photos with their round, and the session titles', () async {
    final repos = [for (var i = 0; i < 4; i++) await _guest()];
    final [a, b, c, d] = repos; // d is 16 or 17
    final roomId = await a.createRoom('Ana', isMinor: false);
    final code = (await a.load(roomId)).code;
    await b.joinRoom(code, 'Ben', isMinor: false);
    await c.joinRoom(code, 'Cy', isMinor: false);
    await d.joinRoom(code, 'Dee', isMinor: true);
    final ids = [for (final r in repos) (await r.load(roomId)).me.id];
    final adults = [0, 1, 2];

    await a.advance(roomId);
    await a.advance(roomId, expected: Phase.intro);
    final round = (await a.load(roomId)).round!.id;
    for (final r in repos) {
      await r.submitAnswer(round, 'answer');
    }
    await a.advance(roomId, expected: Phase.answer);
    final views = [for (final r in repos) await r.load(roomId)];
    final author = views.indexWhere((v) => v.iAmAuthor);
    // The fall guy: an adult who isn't the author. Everyone else wrongly names them.
    final fall = adults.firstWhere((i) => i != author);

    final snapOf = <(int, int), String>{};
    for (var i = 0; i < 4; i++) {
      for (var k = 1; k <= 3; k++) {
        final t = (i + k) % 4;
        final id = await repos[i].takeSnap(round, ids[t]);
        await repos[i].uploadSnapPhoto(roomId, id, placeholderPhoto('$t', width: 64, height: 64));
        snapOf[(i, t)] = id;
      }
      if (i == author) continue;
      await repos[i].lockIn(round, ids[i == fall ? author : fall]);
    }
    final wrongGuessers = [for (var i = 0; i < 4; i++) if (i != author && i != fall) i];

    await a.advance(roomId, expected: Phase.hunt);
    // An adult removes one photo of themselves.
    final removedBy = adults.firstWhere((i) => i != fall);
    final removed = snapOf[((removedBy + 1) % 4, removedBy)]!;
    await repos[removedBy].removeMyPhoto(roomId, removed);

    // Votes: everyone picks the same snap of an adult, unless it's their own.
    await a.advance(roomId, expected: Phase.reveal);
    final star = snapOf[(1, 2)]!; // Ben's snap of Cy
    for (var i = 0; i < 4; i++) {
      await repos[i].vote(round, i == 1 ? snapOf[(0, 1)]! : star);
    }

    // Before the end there's no album.
    await expectLater(c.client.rpc('session_titles', params: {'p_room': roomId}), throwsA(anything));

    for (var i = 0; i < 60 && (await a.load(roomId)).status != 'finished'; i++) {
      await a.advance(roomId);
    }

    final album = await c.loadAlbum(roomId);
    // 12 snaps − 3 of the 16/17-year-old − 1 removed.
    expect(album.entries, hasLength(8));
    expect(album.entries.any((e) => e.snap.taggedId == ids[3]), isFalse);
    expect(album.entries.any((e) => e.snap.id == removed), isFalse);
    expect(album.entries.every((e) => e.photoUrlOk), isTrue);
    final first = album.entries.first;
    expect((first.roundNumber, first.type, first.answer, first.authorId),
        (1, RoundType.whoWroteIt, 'answer', ids[author]));

    expect(album.title(TitleKind.fallGuy)!.playerIds, [ids[fall]]);
    expect(album.title(TitleKind.fallGuy)!.count, wrongGuessers.length);
    expect(album.title(TitleKind.mastermind)!.playerIds, [ids[author]]);
    expect(album.title(TitleKind.photoOfTheNight)!.snapId, star);
    expect(album.title(TitleKind.photoOfTheNight)!.count, 3);
    // Everyone was snapped three times, so all four share Ghost.
    expect(album.title(TitleKind.ghost)!.playerIds.toSet(), ids.toSet());

    // Someone outside the room sees nothing.
    final outsider = await _guest();
    expect((await outsider.loadAlbum(roomId)).entries, isEmpty);
    await expectLater(
        outsider.client.rpc('session_titles', params: {'p_room': roomId}), throwsA(anything));

    for (final r in [...repos, outsider]) {
      await r.dispose();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('realtime: other players hear about joins and phase changes', () async {
    final repos = [for (var i = 0; i < 4; i++) await _guest()];
    final [a, b, c, d] = repos;
    final roomId = await a.createRoom('Ana', isMinor: false);
    final code = (await a.load(roomId)).code;
    await b.joinRoom(code, 'Ben', isMinor: false);

    var events = 0;
    b.watch(roomId, () => events++);
    Future<void> waitFor(String what) async {
      final before = events;
      for (var i = 0; i < 50 && events == before; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(events, greaterThan(before), reason: 'no realtime event for $what');
    }

    await Future<void>.delayed(const Duration(seconds: 1)); // let the channel join
    await c.joinRoom(code, 'Cy', isMinor: false);
    await waitFor('a player joining');
    await d.joinRoom(code, 'Dee', isMinor: false);
    await waitFor('another player joining');

    await a.advance(roomId); // start
    await waitFor('the host starting');
    await a.advance(roomId, expected: Phase.intro);
    await waitFor('a phase change');

    for (final r in repos) {
      await r.dispose();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 1)));

  test('profiles and groups: invite, privacy, one game at a time, ownership', () async {
    final a = await _guest(), b = await _guest(), stranger = await _guest();
    final accA = AccountRepository(a.client),
        accB = AccountRepository(b.client),
        accS = AccountRepository(stranger.client);

    // Profiles: name and selfie, saved once.
    expect((await accA.loadProfile())!.complete, isFalse);
    await accA.saveProfile('Ana', selfieJpeg: placeholderPhoto('Ana'));
    await accB.saveProfile('Ben', selfieJpeg: placeholderPhoto('Ben'));
    await accS.saveProfile('Sid', selfieJpeg: placeholderPhoto('Sid'));
    final pa = (await accA.loadProfile())!;
    expect(pa.complete, isTrue);
    expect(pa.name, 'Ana');
    expect(await accA.downloadMySelfie(), isNotNull);
    // Renaming keeps the selfie.
    await accA.saveProfile('Ana B');
    expect((await accA.loadProfile())!.selfiePath, pa.selfiePath);
    await accA.saveProfile('Ana');

    // Can't upload over someone else's profile photo.
    await expectLater(
      b.client.storage.from('profiles').uploadBinary('${pa.id}.jpg', placeholderPhoto('x'),
          fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true)),
      throwsA(isA<StorageException>()),
    );

    // Group with an invite.
    final gid = await accA.createGroup('  Uni friends ');
    final g = (await accA.myGroups()).single;
    expect(g.name, 'Uni friends');
    expect(g.isOwner, isTrue);
    expect(g.inviteCode, matches(RegExp(r'^[A-HJ-NP-Z2-9]{8}$')));

    // Strangers can preview but not read the group or its members' profiles.
    final preview = (await accS.previewGroup(g.inviteCode))!;
    expect((preview.name, preview.members, preview.alreadyIn), ('Uni friends', 1, false));
    expect(await stranger.client.from('groups').select(), isEmpty);
    expect(await stranger.client.from('profiles').select().eq('id', pa.id), isEmpty);
    expect(await accS.members(gid), isEmpty);
    await expectLater(accS.previewGroup('ZZZZZZZZ'), completion(isNull));
    await expectLater(accB.joinGroup('ZZZZZZZZ'), throwsA(isA<PostgrestException>()));

    // B joins (twice is fine) and now sees A's profile and photo.
    expect(await accB.joinGroup(g.inviteCode.toLowerCase()), gid);
    await accB.joinGroup(g.inviteCode);
    final members = await accB.members(gid);
    expect(members.map((m) => m.name), ['Ana', 'Ben']);
    expect(members.every((m) => m.selfieUrl != null), isTrue);
    expect((await b.client.from('profiles').select().eq('id', pa.id)).single['name'], 'Ana');
    expect((await accB.myGroups()).single.isOwner, isFalse);
    await expectLater(accB.renameGroup(gid, 'Mine now'), throwsA(isA<PostgrestException>()));

    // A starts a game; B sees it live and joins; a second start returns the same room.
    final roomId = await a.client
        .rpc('start_group_game', params: {'p_group': gid, 'p_is_minor': false})
        .then((r) => (r as Map)['id'] as String);
    final live = (await accB.myGroups()).single;
    expect(live.liveStatus, 'lobby');
    expect(await accB.startGroupGame(gid, isMinor: false), roomId);
    final players = await a.client.from('players').select('name').eq('room_id', roomId);
    expect(players.map((p) => p['name']).toSet(), {'Ana', 'Ben'});
    expect(await accS.startGroupGame(gid, isMinor: false).then((_) => 'ok', onError: (_) => 'no'), 'no');

    // When the game ends, the group is free for a new one.
    await a.client.rpc('_end_session', params: {'p_room': roomId}).catchError((_) => null);
    // _end_session is internal; finish through the service role if we have it.
    if (_secretKey.isNotEmpty) {
      final admin = SupabaseClient(_url, _secretKey);
      await admin.from('rooms').update({'status': 'finished'}).eq('id', roomId);
      expect((await accB.myGroups()).single.liveCode, isNull);
    }

    // Owner leaves: B takes over. Last one out deletes the group.
    await accA.leaveGroup(gid);
    expect(await accA.myGroups(), isEmpty);
    expect((await accB.myGroups()).single.isOwner, isTrue);
    await accB.renameGroup(gid, 'Ben’s crew');
    expect((await accB.myGroups()).single.name, 'Ben’s crew');
    await accB.leaveGroup(gid);
    expect(await accS.previewGroup(g.inviteCode), isNull);

    for (final r in [a, b, stranger]) {
      await r.dispose();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 1)));
}

extension on AlbumEntry {
  bool get photoUrlOk => snap.photoUrl != null && snap.photoUrl!.contains('/sign/');
}
