import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../game/account.dart';
import '../../game/models.dart';
import '../../game/session_controller.dart';
import 'qr_scanner.dart';
import 'selfie_sheet.dart';
import '../../widgets/chunky.dart';
import '../../widgets/player_avatar.dart';

enum AgeBand { under16, sixteenSeventeen, adult }

const _ageKey = 'caught_ya.age_band';

/// Screen 2 · Join (and Host): room code, name, lobby selfie, age (R2, R26).
class JoinScreen extends ConsumerStatefulWidget {
  const JoinScreen({
    super.key,
    this.hosting = false,
    this.initialCode,
    this.groupId,
  });

  final bool hosting;
  final String? initialCode;

  /// Hosting a game for this group (from the group screen).
  final String? groupId;

  @override
  ConsumerState<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends ConsumerState<JoinScreen> {
  late final _code = TextEditingController(text: widget.initialCode ?? '');
  late final _name = TextEditingController(
    text: ref.read(accountProvider).profile?.name ?? '',
  );
  AgeBand? _age;
  Uint8List? _selfie;
  bool _busy = false;

  /// Show the name and selfie fields. Off when the profile already has both,
  /// so signed-in players just pick a room and go.
  late bool _editing = !(ref.read(accountProvider).profile?.complete ?? false);

  @override
  void initState() {
    super.initState();
    // Remember the age answer from last time (never "under 16").
    SharedPreferences.getInstance().then((prefs) {
      final saved = prefs.getString(_ageKey);
      final band = AgeBand.values.where((b) => b.name == saved).firstOrNull;
      if (mounted && _age == null && band != null && band != AgeBand.under16) {
        setState(() => _age = band);
      }
    });
    // Start from the profile selfie; retaking only changes this room's copy.
    ref.read(accountProvider.notifier).mySelfie().then((bytes) {
      if (mounted && bytes != null && _selfie == null) {
        setState(() => _selfie = bytes);
      }
    });
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  bool get _valid =>
      (widget.hosting || _code.text.trim().length >= 4) &&
      _name.text.trim().isNotEmpty &&
      (_selfie != null || !_editing) &&
      _age != null &&
      _age != AgeBand.under16;

  Future<void> _submit() async {
    final ctrl = ref.read(sessionProvider.notifier);
    final minor = _age == AgeBand.sixteenSeventeen;
    setState(() => _busy = true);
    try {
      _selfie ??= await ref.read(accountProvider.notifier).mySelfie();
      await (await SharedPreferences.getInstance()).setString(
        _ageKey,
        _age!.name,
      );
      if (widget.hosting) {
        await ctrl.hostRoom(
          _name.text.trim(),
          isMinor: minor,
          selfie: _selfie,
          groupId: widget.groupId,
        );
      } else {
        await ctrl.joinRoom(
          _code.text.trim(),
          _name.text.trim(),
          isMinor: minor,
          selfie: _selfie,
        );
      }
      if (mounted) context.go('/rules');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ScreenScaffold(
      title: widget.groupId != null
          ? 'Start a game'
          : widget.hosting
          ? 'Quick room'
          : 'Join room',
      bottom: ChunkyButton(
        label: widget.groupId != null
            ? 'Start game for the group'
            : widget.hosting
            ? 'Create room'
            : 'Join room',
        onPressed: _valid && !_busy ? _submit : null,
      ),
      children: [
        if (!widget.hosting) ...[
          Text('Got a code?', style: t.headlineMedium),
          const SizedBox(height: 16),
          TextField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            textAlign: TextAlign.center,
            maxLength: 6,
            style: t.headlineMedium?.copyWith(letterSpacing: 8),
            decoration: const InputDecoration(
              hintText: 'NEWT7',
              counterText: '',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          ChunkyButton(
            label: 'Scan the host’s QR',
            icon: Icons.qr_code_scanner_rounded,
            color: CY.card,
            onPressed: () async {
              final code = await scanRoomCode(context);
              if (code != null && mounted) {
                setState(() => _code.text = code);
              }
            },
          ),
          const SizedBox(height: 20),
        ],
        if (_editing) ...[
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Your name'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          SelfieCard(
            bytes: _selfie,
            onTake: () async {
              final shot = await takeSelfie(
                context,
                label: _name.text.trim().isEmpty ? 'me' : _name.text.trim(),
              );
              if (shot != null) setState(() => _selfie = shot);
            },
          ),
        ] else
          _PlayingAs(
            name: _name.text.trim(),
            selfie: _selfie,
            selfieUrl: ref.watch(accountProvider).profile?.selfieUrl,
            onChange: () => setState(() => _editing = true),
          ),
        const SizedBox(height: 20),
        Text('How old are you?', style: t.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final (band, label) in [
              (AgeBand.under16, 'Under 16'),
              (AgeBand.sixteenSeventeen, '16–17'),
              (AgeBand.adult, '18+'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _age == band,
                onSelected: (_) => setState(() => _age = band),
                side: CY.border,
                selectedColor: CY.teal,
              ),
          ],
        ),
        if (_age == AgeBand.under16) ...[
          const SizedBox(height: 12),
          ChunkyCard(
            color: CY.pink,
            child: Text(
              'Caught Ya! is for players aged 16 and over.',
              style: t.bodyLarge,
            ),
          ),
        ],
        if (_age == AgeBand.sixteenSeventeen) ...[
          const SizedBox(height: 12),
          Text(
            'You can play! Photos of you are shown at the reveal, then deleted. '
            'They’re never saved to the album.',
            style: t.bodyMedium?.copyWith(color: CY.inkSoft),
          ),
        ],
      ],
    );
  }
}

/// "Playing as" card: the profile's name and selfie, with a way to change
/// them for this room only.
class _PlayingAs extends StatelessWidget {
  const _PlayingAs({
    required this.name,
    required this.onChange,
    this.selfie,
    this.selfieUrl,
  });

  final String name;
  final Uint8List? selfie;
  final String? selfieUrl;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ChunkyCard(
      child: Row(
        children: [
          PlayerAvatar(
            player: Player(
              id: 'me',
              name: name,
              selfieBytes: selfie,
              selfieUrl: selfieUrl,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Playing as',
                  style: t.labelMedium?.copyWith(color: CY.inkSoft),
                ),
                Text(name, style: t.titleLarge),
              ],
            ),
          ),
          TextButton(onPressed: onChange, child: const Text('Change')),
        ],
      ),
    );
  }
}
