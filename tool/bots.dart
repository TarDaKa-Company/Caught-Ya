// Bot players for testing a room from one phone:
//
//   dart run tool/bots.dart <ROOM_CODE> [count]      join your room
//   dart run tool/bots.dart host [count] [seconds]   a bot hosts; you join
//   dart run tool/bots.dart group <INVITE> [count]   join your group, then
//                                                    join its next game
//
// Reads SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY from the environment.
// Each bot answers, takes three snaps, locks in, and votes, then waits for
// the next phase. In host mode the host bot prints the room code, starts
// once 4 players are in, and moves the room on every [seconds] (default 6),
// so a whole session can be watched from one device. Stop with Ctrl+C.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:caught_ya/data/account_repository.dart';
import 'package:caught_ya/data/room_repository.dart';
import 'package:caught_ya/game/models.dart';
import 'package:caught_ya/media/photo.dart';
import 'package:supabase/supabase.dart';

const _names = [
  'Jordan',
  'Mei',
  'Priya',
  'Sam',
  'Alex',
  'Noor',
  'Kai',
  'Lena',
  'Omar',
];
const _answers = [
  'I can juggle three oranges',
  'Pineapple on pizza, obviously',
  'Reorganise my sock drawer',
  'People who clap when the plane lands',
  'Middle-earth, second breakfast and all',
];

late final String _url;
late final String _key;

Future<RoomRepository> _bot() async {
  final repo = RoomRepository(
    SupabaseClient(
      _url,
      _key,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    ),
  );
  await repo.ensureSignedIn();
  return repo;
}

Future<void> _setUp(RoomRepository repo, String roomId, int i) async {
  await repo.agree(roomId);
  final me = (await repo.load(roomId)).me;
  await repo.uploadSelfie(
    roomId,
    me.id,
    placeholderPhoto(_names[i], seed: i, width: 240, height: 240),
  );
  stdout.writeln('${_names[i]} joined');
}

Future<void> main(List<String> args) async {
  final url = Platform.environment['SUPABASE_URL'];
  final key = Platform.environment['SUPABASE_PUBLISHABLE_KEY'];
  if (args.isEmpty || url == null || key == null) {
    stderr.writeln(
      'usage: SUPABASE_URL=... SUPABASE_PUBLISHABLE_KEY=... '
      'dart run tool/bots.dart (CODE [count] | host [count] [seconds] | group INVITE [count])',
    );
    exit(64);
  }
  _url = url;
  _key = key;
  final rng = Random();
  if (args[0] == 'group') {
    await _groupBots(args[1], args.length > 2 ? int.parse(args[2]) : 3, rng);
    return;
  }
  final hosting = args[0] == 'host';
  final count = args.length > 1 ? int.parse(args[1]) : 3;

  String code;
  RoomRepository? host;
  String? hostRoom;
  if (hosting) {
    host = await _bot();
    hostRoom = await host.createRoom(_names[0], isMinor: false);
    await _setUp(host, hostRoom, 0);
    code = (await host.load(hostRoom)).code;
    stdout.writeln('ROOM CODE: $code');
    unawaited(_play(host, hostRoom, _names[0], rng));
  } else {
    code = args[0];
  }

  for (var i = hosting ? 1 : 0; i < count; i++) {
    final repo = await _bot();
    final roomId = await repo.joinRoom(code, _names[i], isMinor: false);
    await _setUp(repo, roomId, i);
    unawaited(_play(repo, roomId, _names[i], rng));
  }

  if (host != null) {
    final seconds = args.length > 2 ? int.parse(args[2]) : 6;
    await _drive(host, hostRoom!, Duration(seconds: seconds));
  }
}

/// Group mode: each bot makes a profile and joins the group, then waits
/// for a member to start the group's game and plays it.
Future<void> _groupBots(String invite, int count, Random rng) async {
  for (var i = 0; i < count; i++) {
    final repo = await _bot();
    final account = AccountRepository(repo.client);
    final name = _names[i];
    await account.saveProfile(
      name,
      selfieJpeg: placeholderPhoto(name, seed: i, width: 240, height: 240),
    );
    final groupId = await account.joinGroup(invite);
    stdout.writeln('$name joined the group');
    unawaited(() async {
      while (true) {
        await Future<void>.delayed(const Duration(seconds: 2));
        try {
          final g = (await account.myGroups()).firstWhere((g) => g.id == groupId);
          if (g.liveStatus != 'lobby') continue;
          final roomId = await repo.joinRoom(g.liveCode!, name, isMinor: false);
          await _setUp(repo, roomId, i);
          stdout.writeln('$name joined game ${g.liveCode}');
          await _play(repo, roomId, name, rng);
          return;
        } catch (e) {
          stdout.writeln('$name: retrying after ${e.runtimeType}');
        }
      }
    }());
  }
}

/// Host mode: start at 4 players, then move on every [every].
Future<void> _drive(RoomRepository host, String roomId, Duration every) async {
  while ((await host.load(roomId)).players.length < RoomLimits.minPlayers) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  await Future<void>.delayed(const Duration(seconds: 3));
  await host.advance(roomId);
  stdout.writeln('host: started');
  while (true) {
    await Future<void>.delayed(every);
    try {
      final s = await host.load(roomId);
      if (s.status == 'finished') {
        stdout.writeln('host: session over');
        exit(0);
      }
      if (s.paused || s.round == null) continue;
      await host.advance(roomId, expected: s.round!.phase);
      stdout.writeln(
        'host: round ${s.round!.number} ${s.round!.phase.name} → next',
      );
    } on PostgrestException catch (e) {
      stdout.writeln('host: ${e.message}');
    } catch (e) {
      // Network blip: keep going, the next loop retries.
      stdout.writeln('host: retrying after ${e.runtimeType}');
    }
  }
}

Future<void> _play(
  RoomRepository repo,
  String roomId,
  String name,
  Random rng,
) async {
  String? done; // "<round>/<phase>" this bot has already acted on
  while (true) {
    await Future<void>.delayed(Duration(milliseconds: 800 + rng.nextInt(800)));
    try {
      final s = await repo.load(roomId);
      if (s.status == 'finished') {
        stdout.writeln('$name: session over');
        return;
      }
      final r = s.round;
      if (r == null || s.paused) continue;
      final key = '${r.id}/${r.phase.name}';
      if (done == key) continue;

      switch (r.phase) {
        case Phase.answer:
          await repo.submitAnswer(r.id, _answers[rng.nextInt(_answers.length)]);
        case Phase.hunt:
          final others = s.players.where((p) => p.id != s.me.id).toList()
            ..shuffle(rng);
          final targets = others.take(3).toList();
          for (final t in targets) {
            await Future<void>.delayed(
              Duration(milliseconds: 300 + rng.nextInt(1500)),
            );
            final snapId = await repo.takeSnap(r.id, t.id);
            await repo.uploadSnapPhoto(
              roomId,
              snapId,
              placeholderPhoto('${t.name}\nby $name', seed: rng.nextInt(5)),
            );
          }
          await repo.lockIn(r.id, targets[rng.nextInt(targets.length)].id);
        case Phase.vote:
          final options = s.roundSnaps
              .where((x) => x.snapperId != s.me.id)
              .toList();
          if (options.isNotEmpty) {
            await repo.vote(r.id, options[rng.nextInt(options.length)].id);
          }
        default:
          break;
      }
      done = key;
      stdout.writeln('$name: ${r.number} ${r.phase.name} ✓');
    } on PostgrestException catch (e) {
      stdout.writeln('$name: ${e.message}');
    } catch (e) {
      // Network blip: keep going, the next loop retries.
      stdout.writeln('$name: retrying after ${e.runtimeType}');
    }
  }
}
