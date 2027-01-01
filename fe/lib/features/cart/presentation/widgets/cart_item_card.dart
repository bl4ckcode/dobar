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
    final compact = context.hubCompact;
    final narrow = context.hubNarrow;
    final stacked = narrow || context.hubLargeText;
    final gap = compact ? 10.0 : 13.0;
    final remove = change == null
        ? null
        : Transform.translate(
            offset: stacked ? Offset.zero : const Offset(8, -5),
            child: HubIconButton(
              icon: LucideIcons.trash,
              size: 16,
              hoverColor: context.hubError,
              tooltip: l10n.cart_item_remove_named(item.menuItemName),
              onPressed: () => change(0),
            ),
          );
    final quantity = change == null
        ? Text('× ${item.quantity}', style: context.hubText(16))
        : _QuantityStepper(
            item: item,
            canIncrease: !unavailable,
            onChanged: change,
          );
    final summary = Row(
      children: [
        Container(
          width: narrow
              ? 64
              : compact
              ? 60
              : 68,
          height: narrow
              ? 64
              : compact
              ? 68
              : 76,
          decoration: BoxDecoration(
            color: context.hubFill,
            borderRadius: BorderRadius.circular(BarzRadii.lg),
          ),
          child: Icon(
            LucideIcons.utensils_crossed,
            size: 30,
            color: context.dobarColors.labelSecondary,
          ),
        ),
        SizedBox(width: gap),
        Expanded(
          child: Opacity(
            opacity: unavailable ? 0.6 : 1,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.menuItemName,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.hubHeading(compact ? 13 : 14),
                ),
                const SizedBox(height: BarzSpacing.sm),
                Text(
                  formatBrl(item.unitPrice),
                  style: context.hubText(
                    14,
                    color: context.hubAccent,
                    weight: FontWeight.w600,
                  ),
                ),
                if (unavailable) ...[
                  const SizedBox(height: BarzSpacing.sm),
                  Text(
                    l10n.cart_item_unavailable,
                    style: context.hubText(11, color: context.hubError),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
    return HubCard(
      padding: EdgeInsets.all(compact ? 12 : 15),
      child: stacked
          ? Column(
              children: [
                summary,
                SizedBox(height: gap),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [remove ?? const SizedBox.shrink(), quantity],
                ),
              ],
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: summary),
                  SizedBox(width: gap),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: compact ? 5 : 8,
                    children: [?remove, quantity],
                  ),
                ],
              ),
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
          constraints: BoxConstraints(minWidth: context.hubCompact ? 22 : 27),
          child: Text(
            '${item.quantity}',
            textAlign: TextAlign.center,
            style: context.hubText(12, weight: FontWeight.w600),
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
      style:
          IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ).copyWith(
            side: context.hubSide(
              context.dobarColors.buttonPrimary.withValues(
                alpha: onPressed == null ? 0.3 : 0.7,
              ),
            ),
          ),
      icon: Icon(icon, size: 15),
    ),
  );
}
