import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../app/test_mode.dart';
import '../data/account_repository.dart';
import '../data/backend.dart';
import '../media/photo.dart';

/// "Continue as test player" (an anonymous login) on the sign-in screen.
/// Only in test builds, so a phone on Wi-Fi can try the game quickly.
const testLoginAllowed = testMode;

/// Shortest password the sign-up form accepts (Supabase's default is 6).
const minPasswordLength = 8;

class AccountState {
  const AccountState({this.user, this.profile, this.loaded = false});

  final User? user;
  final Profile? profile;

  /// The profile has been fetched for [user] (or there's no user).
  final bool loaded;

  bool get signedIn => user != null;
  bool get isTester => user?.isAnonymous ?? false;
  bool get needsProfile => signedIn && loaded && !(profile?.complete ?? false);
}

final accountProvider = NotifierProvider<AccountController, AccountState>(
  AccountController.new,
);

final accountRepoProvider = Provider<AccountRepository>(
  (ref) => AccountRepository(Backend.client),
);

class AccountController extends Notifier<AccountState> {
  StreamSubscription<AuthState>? _sub;
  Uint8List? _selfie;

  /// A route to open once sign-in (and profile setup) is done, e.g. the
  /// join link that sent someone to the sign-in screen. Not reactive.
  String? pendingRoute;

  AccountRepository get _repo => ref.read(accountRepoProvider);

  @override
  AccountState build() {
    ref.onDispose(() => _sub?.cancel());
    if (!Backend.enabled) return const AccountState(loaded: true);
    final auth = Backend.client.auth;
    _sub = auth.onAuthStateChange.listen((e) {
      final user = e.session?.user;
      if (user?.id != state.user?.id) unawaited(_load(user));
    });
    return AccountState(user: auth.currentUser);
  }

  /// Checks the saved login and loads its profile. Call once at startup.
  Future<void> ready() async {
    if (!Backend.enabled) return;
    // A link saved before an older build left the page to sign in.
    try {
      final prefs = await SharedPreferences.getInstance();
      pendingRoute = prefs.getString(_pendingKey);
      await prefs.remove(_pendingKey);
    } catch (_) {}
    final auth = Backend.client.auth;
    var user = auth.currentUser;
    if (user != null) {
      try {
        user = (await auth.getUser()).user;
      } on AuthException {
        user = null;
      } catch (_) {
        // Offline: trust the saved login and try again later.
      }
      // A leftover guest login from before accounts, in a build that
      // doesn't allow testers.
      if (user != null && user.isAnonymous && !testLoginAllowed) user = null;
      if (user == null) {
        try {
          await auth.signOut();
        } catch (_) {}
      }
    }
    await _load(user);
  }

  Future<void> _load(User? user) async {
    _selfie = null;
    if (user == null) {
      state = const AccountState(loaded: true);
      return;
    }
    state = AccountState(user: user);
    try {
      state = AccountState(
        user: user,
        profile: await _repo.loadProfile(),
        loaded: true,
      );
    } catch (e) {
      debugPrint('Caught Ya!: profile load failed ($e)');
      state = AccountState(
        user: user,
        profile: Profile(id: user.id),
        loaded: true,
      );
    }
  }

  static const _pendingKey = 'caught_ya.after_sign_in';

  /// Signs in with an email and password from the sign-in screen.
  Future<void> signInWithEmail(String email, String password) async {
    final res = await Backend.client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    await _load(res.user);
  }

  /// Creates an account. Returns false when the project still asks people to
  /// confirm their email first, so there's no login yet.
  Future<bool> signUpWithEmail(String email, String password) async {
    final res = await Backend.client.auth.signUp(
      email: email.trim(),
      password: password,
    );
    if (res.session == null) return false;
    await _load(res.user);
    return true;
  }

  Future<void> signInAsTester() async {
    if (!testLoginAllowed) return;
    final res = await Backend.client.auth.signInAnonymously();
    await _load(res.user);
  }

  Future<void> signOut() async {
    await Backend.client.auth.signOut();
    await _load(null);
  }

  /// Saves name and (optionally) a new selfie, shrunk for upload.
  Future<void> saveProfile(String name, {Uint8List? selfie}) async {
    final jpeg = selfie == null
        ? null
        : await compute(prepareForUpload, selfie);
    await _repo.saveProfile(name.trim(), selfieJpeg: jpeg);
    if (jpeg != null) _selfie = jpeg;
    state = AccountState(
      user: state.user,
      profile: await _repo.loadProfile(),
      loaded: true,
    );
  }

  /// The profile selfie's bytes, for a room's own copy.
  Future<Uint8List?> mySelfie() async {
    if (_selfie != null || state.profile?.selfiePath == null) return _selfie;
    return _selfie = await _repo.downloadMySelfie();
  }
}

/// My groups. Refreshes when a game starts or someone joins or leaves.
final groupsProvider = FutureProvider.autoDispose<List<GroupSummary>>((
  ref,
) async {
  final uid = ref.watch(accountProvider.select((s) => s.user?.id));
  if (uid == null || !Backend.enabled) return const [];
  final repo = ref.read(accountRepoProvider);
  final cancel = repo.watchGroups(ref.invalidateSelf);
  ref.onDispose(cancel);
  return repo.myGroups();
});

final groupMembersProvider = FutureProvider.autoDispose
    .family<List<GroupMember>, String>((ref, groupId) async {
      // Re-fetch whenever the group list changes (someone joined or left).
      await ref.watch(groupsProvider.future);
      return ref.read(accountRepoProvider).members(groupId);
    });
