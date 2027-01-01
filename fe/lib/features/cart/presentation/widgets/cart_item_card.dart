import 'package:barz/core/design/components/press_scale.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/money.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class CartItemCard extends StatelessWidget {
  const CartItemCard({
    super.key,
    required this.item,
    this.onQuantityChanged,
    this.unavailable = false,
  });

  final CartItemModel item;
  final ValueChanged<int>? onQuantityChanged;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final change = onQuantityChanged;
    final stacked =
        MediaQuery.textScalerOf(context).scale(1) > 1.3 ||
        MediaQuery.sizeOf(context).width < 360;
    final remove = change == null
        ? null
        : IconButton(
            tooltip: l10n.cart_item_remove_named(item.menuItemName),
            onPressed: () => change(0),
            color: context.dobarColors.labelSecondary,
            icon: const Icon(LucideIcons.trash, size: 17),
          );
    final quantity = change == null
        ? Text('× ${item.quantity}', style: context.hubText(14))
        : _QuantityStepper(
            item: item,
            canIncrease: !unavailable,
            onChanged: change,
          );
    final summary = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 64,
          height: 72,
          decoration: BoxDecoration(
            color: context.dobarColors.buttonPrimary.withValues(
              alpha: context.isDark ? 0.1 : 0.25,
            ),
            borderRadius: BorderRadius.circular(BarzRadii.lg),
          ),
          child: Icon(
            LucideIcons.utensils_crossed,
            size: 28,
            color: context.hubAccent,
          ),
        ),
        const SizedBox(width: BarzSpacing.md),
        Expanded(
          child: Opacity(
            opacity: unavailable ? 0.7 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.menuItemName,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.hubHeading(15),
                ),
                const SizedBox(height: BarzSpacing.sm),
                Text(
                  formatBrl(item.unitPrice),
                  style: context.hubText(
                    15,
                    color: context.hubAccent,
                    weight: FontWeight.w600,
                  ),
                ),
                if (unavailable)
                  Text(
                    l10n.cart_item_unavailable,
                    style: context.hubText(12, color: context.hubError),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    return HubCard(
      padding: const EdgeInsets.all(14),
      child: stacked
          ? Column(
              children: [
                summary,
                const SizedBox(height: BarzSpacing.sm),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [remove ?? const SizedBox.shrink(), quantity],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: summary),
                const SizedBox(width: BarzSpacing.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [?remove, quantity],
                ),
              ],
            ),
    );
  }
}

class _QuantityStepper extends StatelessWidget {
  const _QuantityStepper({
    required this.item,
    required this.canIncrease,
    required this.onChanged,
  });

  final CartItemModel item;
  final bool canIncrease;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StepButton(
          icon: LucideIcons.minus,
          tooltip: l10n.cart_item_decrease(item.menuItemName),
          onPressed: () => onChanged(item.quantity - 1),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 28),
          child: Text(
            '${item.quantity}',
            textAlign: TextAlign.center,
            style: context.hubText(14, weight: FontWeight.w600),
          ),
        ),
        _StepButton(
          icon: LucideIcons.plus,
          tooltip: l10n.cart_item_increase(item.menuItemName),
          onPressed: canIncrease ? () => onChanged(item.quantity + 1) : null,
        ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => PressScale(
    enabled: onPressed != null,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      color: context.hubAccent,
      constraints: const BoxConstraints.tightFor(
        width: TouchTargets.minimum,
        height: TouchTargets.minimum,
      ),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(
          color: onPressed == null
              ? context.hubBorder
              : context.dobarColors.buttonPrimary,
        ),
      ),
      icon: Icon(icon, size: 16),
    ),
  );
}
