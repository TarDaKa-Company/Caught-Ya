import 'package:flutter/foundation.dart';

/// Test builds: debug, or any build made with --dart-define=TEST_MODE=true
/// (the Mac preview and the phone-over-Wi-Fi build). They offer
/// "Continue as test player" on the sign-in screen, and use labelled test
/// photos when there's no camera.
const testMode = kDebugMode || bool.fromEnvironment('TEST_MODE');
