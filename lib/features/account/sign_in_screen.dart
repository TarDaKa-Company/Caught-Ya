import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/theme.dart';
import '../../game/account.dart';
import '../../widgets/chunky.dart';

/// Sign in or create an account with email and password. The router moves on
/// once a login exists.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false;
  bool _busy = false;
  bool _hidden = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _email.addListener(_changed);
    _password.addListener(_changed);
  }

  void _changed() => setState(() => _error = null);

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _emailOk =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim());

  bool get _valid =>
      _emailOk &&
      (_creating
          ? _password.text.length >= minPasswordLength
          : _password.text.isNotEmpty);

  Future<void> _submit() async {
    if (!_valid || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ctrl = ref.read(accountProvider.notifier);
    try {
      if (_creating) {
        final ok = await ctrl.signUpWithEmail(_email.text, _password.text);
        if (!ok && mounted) {
          setState(
            () => _error =
                'Check your email for a link to confirm your account, '
                'then come back and sign in.',
          );
        }
      } else {
        await ctrl.signInWithEmail(_email.text, _password.text);
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = _friendly(e));
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              'Couldn’t reach Caught Ya. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendly(AuthException e) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login')) {
      return 'That email and password don’t match.';
    }
    if (m.contains('already registered') ||
        m.contains('already been registered')) {
      return 'There’s already an account with that email. Sign in instead.';
    }
    if (m.contains('not confirmed')) {
      return 'Confirm your email first. Look for the link we sent you.';
    }
    if (m.contains('password')) return e.message;
    if (m.contains('rate limit') || e.statusCode == '429') {
      return 'Too many tries. Wait a minute and try again.';
    }
    return 'Couldn’t sign in. ${e.message}';
  }

  Future<void> _tester() async {
    setState(() => _busy = true);
    try {
      await ref.read(accountProvider.notifier).signInAsTester();
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Couldn’t start a test player. ($e)');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final loading = ref.watch(
      accountProvider.select((s) => s.signedIn && !s.loaded),
    );
    final off = _busy || loading;

    return ScreenScaffold(
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChunkyButton(
            label: _creating ? 'Create account' : 'Sign in',
            icon: Icons.login_rounded,
            onPressed: off || !_valid ? null : _submit,
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: off
                ? null
                : () => setState(() {
                    _creating = !_creating;
                    _error = null;
                  }),
            child: Text(
              _creating
                  ? 'Already have an account? Sign in'
                  : 'New here? Create an account',
            ),
          ),
          if (testLoginAllowed)
            TextButton(
              onPressed: off ? null : _tester,
              child: const Text('Continue as test player'),
            ),
        ],
      ),
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: TagChip('A party photo game'),
        ),
        const SizedBox(height: 16),
        Text('Caught', style: t.displayLarge),
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: CY.teal,
                borderRadius: BorderRadius.circular(14),
                border: Border.fromBorderSide(CY.border),
              ),
              child: Text(
                'Ya!',
                style: t.displayLarge?.copyWith(color: Colors.white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          _creating
              ? 'Make an account to save your name and selfie, and to start games with your groups.'
              : 'Sign in to save your name and selfie, and to start games with your groups.',
          style: t.titleMedium?.copyWith(
            color: CY.inkSoft,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 20),
        AutofillGroup(
          child: Column(
            children: [
              TextField(
                controller: _email,
                enabled: !off,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                enabled: !off,
                obscureText: _hidden,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                autofillHints: [
                  _creating
                      ? AutofillHints.newPassword
                      : AutofillHints.password,
                ],
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: 'Password',
                  helperText: _creating
                      ? 'At least $minPasswordLength characters'
                      : null,
                  suffixIcon: IconButton(
                    tooltip: _hidden ? 'Show password' : 'Hide password',
                    icon: Icon(
                      _hidden
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                    ),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 16),
          ChunkyCard(
            color: CY.pink,
            child: Text(_error!, style: t.bodyMedium),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'Game photos still disappear after each session.',
          style: t.bodyMedium?.copyWith(color: CY.inkSoft),
        ),
        if (loading) ...[
          const SizedBox(height: 24),
          const Center(child: CircularProgressIndicator()),
        ],
      ],
    );
  }
}
