import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/money.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class CheckoutBar extends StatefulWidget {
  const CheckoutBar({
    super.key,
    required this.cart,
    required this.isUpdating,
    required this.bottomClearance,
    required this.onPay,
  });

  final CartModel cart;
  final bool isUpdating;
  final double bottomClearance;
  final VoidCallback onPay;

  @override
  State<CheckoutBar> createState() => _CheckoutBarState();
}

class _CheckoutBarState extends State<CheckoutBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cart = widget.cart;
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final pay = HubPrimaryButton(
      label: widget.isUpdating ? l10n.cart_updating : l10n.cart_pay,
      trailing: widget.isUpdating ? null : LucideIcons.arrow_right,
      onPressed: widget.isUpdating || cart.syncFailed ? null : widget.onPay,
    );
    final total = Semantics(
      button: true,
      expanded: _expanded,
      hint: l10n.cart_summary_toggle,
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        borderRadius: BorderRadius.circular(BarzRadii.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: TouchTargets.comfortable,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.cart_total, style: context.hubMuted(12)),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: orderBadgeMotion(context, 200),
                    child: Icon(
                      LucideIcons.chevron_down,
                      size: 14,
                      color: context.dobarColors.labelSecondary,
                    ),
                  ),
                ],
              ),
              Text(
                formatBrl(cart.total),
                style: context
                    .hubHeading(22)
                    .copyWith(color: context.hubAccent),
              ),
            ],
          ),
        ),
      ),
    );
    return Align(
      heightFactor: 1,
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            20,
            BarzSpacing.md,
            20,
            BarzSpacing.sm + widget.bottomClearance,
          ),
          decoration: BoxDecoration(
            color: context.dobarColors.background,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border.all(color: context.hubBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSize(
                duration: orderBadgeMotion(context, 250),
                alignment: Alignment.bottomCenter,
                child: _expanded
                    ? _CheckoutDetails(cart: cart)
                    : const SizedBox(width: double.infinity),
              ),
              if (stacked) ...[
                Align(alignment: Alignment.centerLeft, child: total),
                const SizedBox(height: BarzSpacing.sm),
                SizedBox(width: double.infinity, child: pay),
              ] else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    total,
                    const SizedBox(width: BarzSpacing.lg),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 290),
                        child: SizedBox(width: double.infinity, child: pay),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: BarzSpacing.sm),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      LucideIcons.shield_check,
                      size: 13,
                      color: context.dobarColors.labelSecondary,
                    ),
                    const SizedBox(width: BarzSpacing.xs),
                    Flexible(
                      child: Text(
                        l10n.cart_review_hint,
                        style: context.hubMuted(11),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckoutDetails extends StatelessWidget {
  const _CheckoutDetails({required this.cart});

  final CartModel cart;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final discount = cart.subtotal - cart.total;
    return Column(
      children: [
        for (final (label, value) in [
          (l10n.cart_subtotal, formatBrl(cart.subtotal)),
          if (discount > 0.004)
            (l10n.cart_discount, '− ${formatBrl(discount)}'),
          if (cart.cashbackEarned > 0)
            (l10n.cart_cashback, '+ ${formatBrl(cart.cashbackEarned)}'),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: BarzSpacing.xs),
            child: Row(
              children: [
                Expanded(child: Text(label, style: context.hubMuted(13))),
                Text(
                  value,
                  style: context.hubText(13, weight: FontWeight.w600),
                ),
              ],
            ),
          ),
        Divider(height: BarzSpacing.xl, color: context.hubBorder),
      ],
    );
  }
}
