/// Face hint (R22): after a snap, check on the phone whether there's a face
/// in it. It's only a hint: a snap with no face found is marked "unclear" and
/// the room checks it at the reveal. Nothing is blocked.
///
/// ML Kit runs on Android and iOS only. Elsewhere (web, desktop) the check is
/// skipped and every snap counts as clear.
library;

export 'face_hint/stub.dart' if (dart.library.io) 'face_hint/mlkit.dart';
