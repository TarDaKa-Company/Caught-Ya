import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase connection. Pass keys at build time:
///
///   flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_PUBLISHABLE_KEY=...
///
/// With no keys the app runs in local demo mode (no backend calls).
abstract final class Backend {
  static const _url = String.fromEnvironment('SUPABASE_URL');
  static const _publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

  static bool get enabled => _url.isNotEmpty && _publishableKey.isNotEmpty;

  static Future<void> init() async {
    if (!enabled) {
      debugPrint('Caught Ya!: no Supabase keys, running in local demo mode');
      return;
    }
    // Players sign in with email and password (see AccountController); rooms stay
    // temporary.
    await Supabase.initialize(url: _url, publishableKey: _publishableKey);
  }

  static SupabaseClient get client => Supabase.instance.client;
}
