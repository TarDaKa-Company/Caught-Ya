import 'dart:async';
import 'dart:typed_data';

import 'package:supabase/supabase.dart';

/// The signed-in person's saved name and selfie.
class Profile {
  const Profile({required this.id, this.name, this.selfiePath, this.selfieUrl});

  final String id;
  final String? name;
  final String? selfiePath;
  final String? selfieUrl;

  /// Name and selfie are both set, so rooms can use them without asking.
  bool get complete => (name ?? '').isNotEmpty && selfiePath != null;
}

class GroupSummary {
  const GroupSummary({
    required this.id,
    required this.name,
    required this.inviteCode,
    required this.isOwner,
    required this.members,
    this.liveCode,
    this.liveStatus,
  });

  final String id;
  final String name;
  final String inviteCode;
  final bool isOwner;
  final int members;

  /// Room code of the group's current game, if one is on.
  final String? liveCode;
  final String? liveStatus; // lobby | playing

  factory GroupSummary.fromJson(Map<String, dynamic> j) => GroupSummary(
        id: j['id'] as String,
        name: j['name'] as String,
        inviteCode: j['invite_code'] as String,
        isOwner: j['role'] == 'owner',
        members: j['members'] as int,
        liveCode: j['live_code'] as String?,
        liveStatus: j['live_status'] as String?,
      );
}

class GroupMember {
  const GroupMember({
    required this.userId,
    required this.name,
    required this.isOwner,
    this.selfieUrl,
  });

  final String userId;
  final String name;
  final bool isOwner;
  final String? selfieUrl;
}

class GroupPreview {
  const GroupPreview(this.name, this.members, this.alreadyIn);
  final String name;
  final int members;
  final bool alreadyIn;
}

const _bucket = 'profiles';

/// Profiles and friend groups (supabase/migrations/20261120000000_profiles_groups.sql).
/// Plain package:supabase so tests can use it from Dart.
class AccountRepository {
  AccountRepository(this.client);

  final SupabaseClient client;

  String? get _uid => client.auth.currentUser?.id;

  Future<String?> _signedUrl(String? path) async {
    if (path == null) return null;
    try {
      return await client.storage.from(_bucket).createSignedUrl(path, 3600);
    } on StorageException {
      return null;
    }
  }

  /// Null if signed out.
  Future<Profile?> loadProfile() async {
    final uid = _uid;
    if (uid == null) return null;
    final row = await client.from('profiles').select().eq('id', uid).maybeSingle();
    if (row == null) return Profile(id: uid);
    final path = row['selfie_path'] as String?;
    return Profile(
      id: uid,
      name: row['name'] as String?,
      selfiePath: path,
      selfieUrl: await _signedUrl(path),
    );
  }

  /// Saves the name, and the selfie if given (already a small JPEG).
  Future<void> saveProfile(String name, {Uint8List? selfieJpeg}) async {
    String? path;
    if (selfieJpeg != null) {
      path = '$_uid.jpg';
      await client.storage.from(_bucket).uploadBinary(
            path,
            selfieJpeg,
            fileOptions: const FileOptions(
                contentType: 'image/jpeg', cacheControl: '60', upsert: true),
          );
    }
    await client.rpc('save_profile', params: {'p_name': name, 'p_selfie_path': path});
  }

  Future<Uint8List?> downloadMySelfie() async {
    try {
      return await client.storage.from(_bucket).download('$_uid.jpg');
    } on StorageException {
      return null;
    }
  }

  Future<List<GroupSummary>> myGroups() async {
    final rows = await client.rpc('my_groups') as List;
    return [for (final r in rows) GroupSummary.fromJson(Map<String, dynamic>.from(r as Map))];
  }

  Future<String> createGroup(String name) async {
    final g = await client.rpc('create_group', params: {'p_name': name});
    return (g as Map)['id'] as String;
  }

  Future<GroupPreview?> previewGroup(String code) async {
    final rows = await client.rpc('group_preview', params: {'p_code': code}) as List;
    if (rows.isEmpty) return null;
    final r = rows.first as Map;
    return GroupPreview(r['name'] as String, r['members'] as int, r['already_in'] as bool);
  }

  Future<String> joinGroup(String code) async {
    final g = await client.rpc('join_group', params: {'p_code': code});
    return (g as Map)['id'] as String;
  }

  Future<void> leaveGroup(String groupId) =>
      client.rpc('leave_group', params: {'p_group': groupId});

  Future<void> renameGroup(String groupId, String name) =>
      client.rpc('rename_group', params: {'p_group': groupId, 'p_name': name});

  Future<List<GroupMember>> members(String groupId) async {
    final rows = await client.rpc('group_members_list', params: {'p_group': groupId}) as List;
    final paths = [
      for (final r in rows)
        if ((r as Map)['selfie_path'] != null) r['selfie_path'] as String,
    ];
    final urls = <String, String>{};
    if (paths.isNotEmpty) {
      try {
        final results =
            await client.storage.from(_bucket).createSignedUrlsResult(paths, 3600);
        for (final r in results.whereType<SignedUrlSuccess>()) {
          urls[r.path] = r.signedUrl;
        }
      } on StorageException {
        // Avatars fall back to initials.
      }
    }
    return [
      for (final r in rows.cast<Map>())
        GroupMember(
          userId: r['user_id'] as String,
          name: (r['name'] as String?) ?? 'New player',
          isOwner: r['role'] == 'owner',
          selfieUrl: urls[r['selfie_path']],
        ),
    ];
  }

  /// Starts the group's game (or returns the one already on). Returns the
  /// room id; the caller becomes host if it's new.
  Future<String> startGroupGame(String groupId, {required bool isMinor}) async {
    final room = await client.rpc('start_group_game',
        params: {'p_group': groupId, 'p_is_minor': isMinor});
    return (room as Map)['id'] as String;
  }

  /// Calls [onChange] when any of my groups changes (a game starts, someone
  /// joins or leaves). Returns a cancel function.
  void Function() watchGroups(void Function() onChange) {
    final ch = client.channel('my-groups-$_uid')
      ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'groups',
          callback: (_) => onChange())
      ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'group_members',
          callback: (_) => onChange())
      ..subscribe();
    return () => unawaited(client.removeChannel(ch));
  }
}
