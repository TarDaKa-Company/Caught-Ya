import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../game/account.dart';
import '../../game/session_controller.dart';
import '../../widgets/chunky.dart';
import '../room/selfie_sheet.dart';

/// Name and selfie, set once and used in every room. [setup] is the
/// first-time version right after sign-in (no back, no sign out).
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.setup = false});

  final bool setup;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  late final _name = TextEditingController(
    text: ref.read(accountProvider).profile?.name ?? _accountName(),
  );
  Uint8List? _selfie;
  bool _busy = false;

  String _accountName() {
    final meta = ref.read(accountProvider).user?.userMetadata ?? const {};
    final full = (meta['full_name'] ?? meta['name'] ?? '') as String;
    final first = full.trim().split(' ').first;
    return first.length > 24 ? first.substring(0, 24) : first;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _hasSelfie =>
      _selfie != null || ref.read(accountProvider).profile?.selfiePath != null;
  bool get _valid => _name.text.trim().isNotEmpty && _hasSelfie;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await ref.read(accountProvider.notifier).saveProfile(_name.text, selfie: _selfie);
      if (!mounted) return;
      // In setup, the router moves on by itself (to a pending link or home).
      if (!widget.setup) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Profile saved')));
        context.pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Couldn’t save. Try again. ($e)')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    await ref.read(sessionProvider.notifier).leaveRoom();
    await ref.read(accountProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final a = ref.watch(accountProvider);
    final email = a.user?.email;

    return ScreenScaffold(
      title: widget.setup ? 'Make your profile' : 'Your profile',
      showBack: !widget.setup,
      bottom: ChunkyButton(
        label: widget.setup ? 'Let’s play' : 'Save',
        onPressed: _valid && !_busy ? _save : null,
      ),
      children: [
        if (widget.setup) ...[
          Text('Who are you?', style: t.headlineMedium),
          const SizedBox(height: 6),
          Text(
            'Friends see this name and selfie in your groups and games.',
            style: t.bodyMedium?.copyWith(color: CY.inkSoft),
          ),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: _name,
          maxLength: 24,
          decoration: const InputDecoration(labelText: 'Your name', counterText: ''),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        SelfieCard(
          bytes: _selfie,
          url: a.profile?.selfieUrl,
          onTake: () async {
            final shot = await takeSelfie(
              context,
              label: _name.text.trim().isEmpty ? 'me' : _name.text.trim(),
            );
            if (shot != null) setState(() => _selfie = shot);
          },
        ),
        if (!widget.setup) ...[
          const SizedBox(height: 28),
          if (a.isTester)
            Text('Signed in as a test player', style: t.bodyMedium)
          else if (email != null)
            Text('Signed in as $email', style: t.bodyMedium),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : _signOut,
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Sign out'),
            ),
          ),
        ],
      ],
    );
  }
}
