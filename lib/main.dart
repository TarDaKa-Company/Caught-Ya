import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/router.dart';
import 'app/theme.dart';
import 'data/backend.dart';
import 'game/account.dart';
import 'game/session_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Backend.init();

  final container = ProviderContainer();
  // Check the saved login and load the profile before the first screen.
  await container.read(accountProvider.notifier).ready();
  // Rejoin the room this phone was in before a reload or restart (R17).
  if (!Backend.enabled || container.read(accountProvider).signedIn) {
    appStartLocation = await container.read(sessionProvider.notifier).restore() ?? '/';
  }
  runApp(UncontrolledProviderScope(container: container, child: const CaughtYaApp()));
}

class CaughtYaApp extends ConsumerWidget {
  const CaughtYaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Caught Ya!',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => Column(
        children: [
          const _ConnectionBanner(),
          Expanded(child: child ?? const SizedBox()),
        ],
      ),
    );
  }
}

/// Shown while this phone can't reach the room; it keeps retrying.
class _ConnectionBanner extends ConsumerWidget {
  const _ConnectionBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lost = ref.watch(sessionProvider.select((s) => s.connectionLost));
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: !lost
          ? const SizedBox(width: double.infinity)
          : Material(
              color: CY.ink,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: CY.card),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('Reconnecting to the room…',
                          style: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.copyWith(color: CY.card)),
                    ),
                  ]),
                ),
              ),
            ),
    );
  }
}
