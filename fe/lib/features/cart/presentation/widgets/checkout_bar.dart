import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/money.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/widgets/hub_motion.dart';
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
    final stacked = context.hubLargeText;
    final compact = context.hubCompact;
    final narrow = context.hubNarrow;
    final wide = context.hubWide;
    final border = BorderSide(color: context.hubBorder);
    final pay = HubPrimaryButton(
      label: widget.isUpdating ? l10n.cart_updating : l10n.cart_pay,
      trailing: widget.isUpdating ? null : LucideIcons.arrow_right,
      fontSize: narrow
          ? 10
          : compact
          ? 11
          : 12,
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
          : const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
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
                  Text(l10n.cart_total, style: context.hubMuted(10)),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: orderBadgeMotion(context, 200),
                    child: Icon(
                      LucideIcons.chevron_down,
                      size: 13,
                      color: context.dobarColors.labelSecondary,
                    ),
                  ),
                ],
              ),
              Text(
                formatBrl(cart.total),
                style: context
                    .hubHeading(
                      narrow
                          ? 20
                          : compact
                          ? 22
                          : 23,
                      spacing: -0.7,
                    )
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
      child: Container(
        width: wide ? 600 : double.infinity,
        padding: EdgeInsets.fromLTRB(
          context.hubGutter,
          15,
          context.hubGutter,
          10 + widget.bottomClearance,
        ),
        decoration: BoxDecoration(
          color: context.dobarColors.background,
          borderRadius: wide
              ? const BorderRadius.vertical(top: Radius.circular(16))
              : null,
          border: wide ? Border.fromBorderSide(border) : Border(top: border),
        ),
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 552),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_expanded) HubReveal(child: _CheckoutDetails(cart: cart)),
                if (stacked) ...[
                  Align(alignment: Alignment.centerLeft, child: total),
                  const SizedBox(height: BarzSpacing.sm),
                  SizedBox(width: double.infinity, child: pay),
                ] else ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      total,
                      SizedBox(width: compact ? 12 : 15),
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 290),
                          child: SizedBox(width: double.infinity, child: pay),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        LucideIcons.shield_check,
                        size: 12,
                        color: context.dobarColors.labelSecondary,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          l10n.cart_review_hint,
                          style: context.hubMuted(9),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, value) in [
          (l10n.cart_subtotal, formatBrl(cart.subtotal)),
          if (discount > 0.004)
            (l10n.cart_discount, '− ${formatBrl(discount)}'),
          if (cart.cashbackEarned > 0)
            (l10n.cart_cashback, '+ ${formatBrl(cart.cashbackEarned)}'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(child: Text(label, style: context.hubText(12))),
                Text(
                  value,
                  style: context.hubText(12, weight: FontWeight.w700),
                ),
              ],
            ),
          ),
        Text(l10n.cart_review_next_step, style: context.hubMuted(10)),
        const SizedBox(height: 15),
        Divider(height: 1, color: context.hubBorder),
        const SizedBox(height: 14),
      ],
    );
  }
}
