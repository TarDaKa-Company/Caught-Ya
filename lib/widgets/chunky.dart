import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../app/theme.dart';

/// Pill button with a thick outline and a hard drop shadow.
class ChunkyButton extends StatelessWidget {
  const ChunkyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.color = CY.teal,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(CY.radiusPill),
          boxShadow: enabled ? CY.hardShadow : null,
        ),
        child: Material(
          color: enabled ? color : CY.cardMuted,
          shape: const StadiumBorder(side: CY.border),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, color: CY.ink, size: 20),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    label.toUpperCase(),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// White card with outline and hard shadow.
class ChunkyCard extends StatelessWidget {
  const ChunkyCard({
    super.key,
    required this.child,
    this.color = CY.card,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final Color color;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(CY.radius),
        border: Border.fromBorderSide(CY.border),
        boxShadow: CY.hardShadow,
      ),
      child: child,
    );
  }
}

/// Small outlined label chip, e.g. "ROUND 1 · WHO WROTE IT".
class TagChip extends StatelessWidget {
  const TagChip(this.label, {super.key, this.color = CY.card});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(CY.radiusPill),
        border: Border.fromBorderSide(CY.border),
      ),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
            ),
      ),
    );
  }
}

/// Standard screen frame: scrollable body with a pinned bottom action.
class ScreenScaffold extends StatelessWidget {
  const ScreenScaffold({
    super.key,
    required this.children,
    this.bottom,
    this.title,
    this.actions,
    this.showBack = true,
    this.leading,
  });

  final List<Widget> children;
  final Widget? bottom;
  final String? title;
  final List<Widget>? actions;
  final Widget? leading;

  /// Hide the app bar's back arrow (e.g. first-time profile setup).
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: title == null
          ? null
          : AppBar(
              backgroundColor: Colors.transparent,
              title: Text(title!, style: Theme.of(context).textTheme.titleLarge),
              centerTitle: true,
              automaticallyImplyLeading: showBack,
              leading: leading,
              actions: actions,
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: children,
                  ),
                ),
                if (bottom != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: SizedBox(width: double.infinity, child: bottom),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// App bar leading: the usual back arrow, or a home button when the screen
/// was opened from a link and there's nothing to go back to.
class HomeIfNoBack extends StatelessWidget {
  const HomeIfNoBack({super.key});

  @override
  Widget build(BuildContext context) => context.canPop()
      ? const BackButton()
      : IconButton(
          tooltip: 'Home',
          icon: const Icon(Icons.home_rounded),
          onPressed: () => context.go('/'),
        );
}
