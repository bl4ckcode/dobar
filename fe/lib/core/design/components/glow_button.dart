import 'package:flutter/material.dart';
import '../tokens/colors.dart';

class GlowButton extends StatefulWidget {
  final String label;
  final VoidCallback? onPressed;
  final Widget? leading;
  final Widget? trailing;
  final int? badgeCount;
  final bool enabled;
  final bool wrapLabel;

  const GlowButton({
    super.key,
    required this.label,
    this.onPressed,
    this.leading,
    this.trailing,
    this.badgeCount,
    this.enabled = true,
    this.wrapLabel = false,
  });

  @override
  State<GlowButton> createState() => _GlowButtonState();
}

class _GlowButtonState extends State<GlowButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final GlowButton(
      :label,
      :onPressed,
      :leading,
      :trailing,
      :badgeCount,
      :enabled,
      :wrapLabel,
    ) = widget;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (leading != null) ...[leading, const SizedBox(width: 8)],
        if (wrapLabel)
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: enabled ? barzDark : textSecondary,
              ),
            ),
          )
        else
          Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: enabled ? barzDark : textSecondary,
            ),
          ),
        if (badgeCount != null && badgeCount > 0) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: barzDark.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$badgeCount',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: enabled ? barzDark : textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
    final button = GestureDetector(
      onTap: enabled ? onPressed : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        foregroundDecoration: _focused
            ? BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.onSurface,
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(8),
              )
            : null,
        decoration: BoxDecoration(
          color: enabled
              ? barzGold
              : (Theme.of(context).brightness == Brightness.dark
                    ? barzDarkMuted
                    : surfaceMuted),
          borderRadius: BorderRadius.circular(8),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: barzGold.withValues(alpha: 0.4),
                    blurRadius: 20,
                    spreadRadius: 2,
                  ),
                  BoxShadow(
                    color: barzGold.withValues(alpha: 0.2),
                    blurRadius: 40,
                    spreadRadius: 0,
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (wrapLabel) Expanded(child: content) else content,
            ?trailing,
          ],
        ),
      ),
    );
    return FocusableActionDetector(
      enabled: enabled && onPressed != null,
      onShowFocusHighlight: (focused) => setState(() => _focused = focused),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => onPressed?.call(),
        ),
        ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
          onInvoke: (_) => onPressed?.call(),
        ),
      },
      child: button,
    );
  }
}
