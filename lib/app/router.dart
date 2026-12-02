import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/backend.dart';
import '../features/account/profile_screen.dart';
import '../features/account/sign_in_screen.dart';
import '../features/groups/group_screen.dart';
import '../features/groups/invite_screen.dart';
import '../features/room/home_screen.dart';
import '../features/room/join_screen.dart';
import '../features/room/lobby_screen.dart';
import '../features/room/rules_screen.dart';
import '../features/play/final_screen.dart';
import '../features/play/play_screen.dart';
import '../game/account.dart';
import '../game/session_controller.dart';

/// Where the app opens: '/' normally, or the room screen after a rejoin.
/// Set once in main() before the app starts. (On web the browser's URL wins,
/// and the redirect below sends it to the right place.)
String appStartLocation = '/';

const _roomRoutes = {'/lobby', '/play', '/final', '/rules'};

/// Screens 1–4 are routes. Screens 5–10 live under /play and switch on the
/// round phase, because the server (not the player) moves the room along.
/// `/join/:code` is the target of the QR code and app/universal links;
/// `/invite/:code` is a group invite.
final routerProvider = Provider<GoRouter>((ref) {
  // Re-run the redirect when the login or profile changes.
  final refresh = ValueNotifier(0);
  ref.listen(accountProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: appStartLocation,
    refreshListenable: refresh,
    redirect: (context, state) {
      final loc = state.matchedLocation;

      // Accounts (only with a backend; demo mode skips them).
      if (Backend.enabled) {
        final a = ref.read(accountProvider);
        final account = ref.read(accountProvider.notifier);
        if (!a.signedIn) {
          if (loc == '/signin') return null;
          // Come back to a join or invite link after signing in.
          if (loc != '/') account.pendingRoute = state.uri.toString();
          return '/signin';
        }
        if (!a.loaded) return null;
        if (a.needsProfile) {
          if (loc == '/profile') return null;
          if (loc != '/' && loc != '/signin') account.pendingRoute = state.uri.toString();
          return '/profile?setup=1';
        }
        if (loc == '/signin' || (loc == '/profile' && state.uri.queryParameters['setup'] == '1')) {
          final to = account.pendingRoute ?? '/';
          account.pendingRoute = null;
          return to;
        }
      }

      final s = ref.read(sessionProvider);
      final inRoom = s.me != null;
      if (_roomRoutes.contains(loc) && !inRoom) return '/';
      // Still in a room (e.g. after a reload): home goes back to it. Leaving
      // is "Back home" on the final screen. Join links still work.
      if (loc == '/' && inRoom && s.online) {
        if (!s.agreedToRules) return '/rules';
        if (s.finished) return '/final';
        return s.started ? '/play' : '/lobby';
      }
      if ((loc == '/lobby' || loc == '/play') && !s.agreedToRules) return '/rules';
      // Screens listen for these changes, but a player can arrive after
      // they happened (e.g. still reading the rules when the host starts).
      if (loc == '/lobby' && s.finished) return '/final';
      if (loc == '/lobby' && s.started) return '/play';
      if (loc == '/play' && s.finished) return '/final';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
      GoRoute(path: '/signin', builder: (_, _) => const SignInScreen()),
      GoRoute(
        path: '/profile',
        builder: (_, st) => ProfileScreen(setup: st.uri.queryParameters['setup'] == '1'),
      ),
      GoRoute(
        path: '/host',
        builder: (_, st) =>
            JoinScreen(hosting: true, groupId: st.uri.queryParameters['group']),
      ),
      GoRoute(path: '/join', builder: (_, _) => const JoinScreen()),
      GoRoute(
        path: '/join/:code',
        builder: (_, st) => JoinScreen(initialCode: st.pathParameters['code']),
      ),
      GoRoute(
        path: '/group/:id',
        builder: (_, st) => GroupScreen(groupId: st.pathParameters['id']!),
      ),
      GoRoute(
        path: '/invite/:code',
        builder: (_, st) => InviteScreen(code: st.pathParameters['code']!.toUpperCase()),
      ),
      GoRoute(path: '/rules', builder: (_, _) => const RulesScreen()),
      GoRoute(path: '/lobby', builder: (_, _) => const LobbyScreen()),
      GoRoute(path: '/play', builder: (_, _) => const PlayScreen()),
      GoRoute(path: '/final', builder: (_, _) => const FinalScreen()),
    ],
  );
});
