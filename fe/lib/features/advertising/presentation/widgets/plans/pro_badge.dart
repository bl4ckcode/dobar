import 'package:barz/core/design/design_system.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class ProBadge extends StatelessWidget {
  final VoidCallback? onUnlock;

  const ProBadge({super.key, this.onUnlock});

  @override
  Widget build(BuildContext context) {
    final ink = context.goldInk;
    final style = barzTextTheme.labelMedium!.copyWith(
      color: ink,
      fontWeight: FontWeight.w700,
    );
    final content = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: BarzSpacing.sm,
        vertical: BarzSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: barzGold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(BarzRadii.md),
        border: Border.all(color: ink.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.crown, size: 14, color: ink),
          const SizedBox(width: BarzSpacing.xs),
          Flexible(child: Text('Dobar Pro', style: style)),
          if (onUnlock != null) ...[
            const SizedBox(width: BarzSpacing.sm),
            Flexible(
              child: Text(
                AppLocalizations.of(context)!.plans_unlock,
                style: style.copyWith(color: context.dobarColors.labelPrimary),
              ),
            ),
          ],
        ],
      ),
    );
    if (onUnlock == null) return content;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onUnlock,
        borderRadius: BorderRadius.circular(BarzRadii.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            alignment: Alignment.centerLeft,
            child: content,
          ),
        ),
      ),
    );
  }
}
