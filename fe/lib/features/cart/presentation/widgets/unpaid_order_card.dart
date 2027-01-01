import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/money.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/orders/presentation/widgets/order_status_style.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class UnpaidOrderCard extends StatelessWidget {
  const UnpaidOrderCard({
    super.key,
    required this.result,
    required this.onResume,
  });

  final CheckoutResult result;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final summary = summarizeItems(
      result.items.map(
        (item) => (quantity: item.quantity, name: item.menuItemName),
      ),
    );
    return HubCard(
      radius: 18,
      padding: const EdgeInsets.all(BarzSpacing.xl),
      borderColor: context.dobarColors.buttonPrimary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Icon(
              LucideIcons.credit_card,
              size: 26,
              color: context.hubAccent,
            ),
          ),
          const SizedBox(height: BarzSpacing.md),
          Semantics(
            header: true,
            child: Text(
              l10n.checkout_pending_order,
              style: context.hubHeading(22),
            ),
          ),
          if (summary.isNotEmpty) ...[
            const SizedBox(height: BarzSpacing.md),
            Text(summary, style: context.hubMuted(13)),
          ],
          const SizedBox(height: BarzSpacing.md),
          Text(
            formatBrl(result.total),
            style: context.hubText(
              22,
              color: context.hubAccent,
              weight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: BarzSpacing.lg),
          HubPrimaryButton(
            label: l10n.checkout_resume_payment,
            trailing: LucideIcons.arrow_right,
            onPressed: onResume,
          ),
        ],
      ),
    );
  }
}
