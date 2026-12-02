/// Room codes and the links the lobby QR encodes (R2).
library;

/// Letters used in room codes: no 0/O, 1/I, so codes read out loud cleanly.
final _code = RegExp(r'^[A-HJ-NP-Z2-9]{4,6}$');

/// Base of join links. Set `--dart-define=JOIN_BASE=https://your.domain/#/join/`
/// for real builds; on web it defaults to wherever the app is served, so a
/// phone on the same network can scan straight into the room.
const _joinBase = String.fromEnvironment('JOIN_BASE');

String joinLink(String code, {Uri? webBase}) {
  if (_joinBase.isNotEmpty) return '$_joinBase$code';
  if (webBase != null) return '${webBase.origin}${webBase.path}#/join/$code';
  return 'https://caughtya.app/join/$code';
}

/// Reads a room code out of whatever a QR held: a join link (with or without
/// a `#/` route) or a bare code. Returns null if there's no code in it.
String? codeFromScan(String raw) {
  final text = raw.trim();
  final bare = text.toUpperCase();
  if (_code.hasMatch(bare)) return bare;

  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  // https://host/join/CODE  or  https://host/#/join/CODE
  final segments = [
    ...uri.pathSegments,
    ...Uri.tryParse(uri.fragment)?.pathSegments ?? const <String>[],
  ];
  final i = segments.lastIndexOf('join');
  if (i < 0 || i + 1 >= segments.length) return null;
  final code = segments[i + 1].toUpperCase();
  return _code.hasMatch(code) ? code : null;
}

/// Group invite codes are 8 letters from the same alphabet.
final _invite = RegExp(r'^[A-HJ-NP-Z2-9]{8}$');

String inviteLink(String code, {Uri? webBase}) {
  if (_joinBase.isNotEmpty) {
    return _joinBase.replaceFirst(RegExp(r'join/?$'), 'invite/') + code;
  }
  if (webBase != null) return '${webBase.origin}${webBase.path}#/invite/$code';
  return 'https://caughtya.app/invite/$code';
}

/// Reads a group invite code from a typed code or a pasted invite link.
String? inviteCodeFrom(String raw) {
  final text = raw.trim();
  final bare = text.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  if (_invite.hasMatch(bare)) return bare;
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  final segments = [
    ...uri.pathSegments,
    ...Uri.tryParse(uri.fragment)?.pathSegments ?? const <String>[],
  ];
  final i = segments.lastIndexOf('invite');
  if (i < 0 || i + 1 >= segments.length) return null;
  final code = segments[i + 1].toUpperCase();
  return _invite.hasMatch(code) ? code : null;
}
