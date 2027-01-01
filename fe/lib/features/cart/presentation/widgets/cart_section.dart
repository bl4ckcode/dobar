import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/cart/presentation/widgets/cart_extras.dart';
import 'package:barz/features/cart/presentation/widgets/cart_item_card.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class CartSection extends StatelessWidget {
  const CartSection({
    super.key,
    required this.panel,
    required this.checkin,
    required this.venueName,
    required this.showHeading,
    required this.priceChanged,
    required this.notes,
    required this.onQuantityChanged,
    required this.onPromotionsChanged,
    required this.onAddMore,
    required this.onCheckin,
    required this.onOpenCheckinMenu,
    required this.onRetry,
  });

  final CartPanelItems panel;
  final CheckinModel? checkin;
  final String? venueName;
  final bool showHeading;
  final bool priceChanged;
  final TextEditingController notes;
  final void Function(CartItemModel item, int quantity) onQuantityChanged;
  final ValueChanged<List<String>> onPromotionsChanged;
  final VoidCallback onAddMore;
  final VoidCallback onCheckin;
  final VoidCallback onOpenCheckinMenu;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = panel.state;
    final cart = state.cart;
    final notices = [
      if (cart.syncFailed)
        HubNotice(
          message: l10n.cart_load_error,
          icon: LucideIcons.circle_alert,
          isError: true,
          onRetry: onRetry,
        ),
      if (priceChanged)
        HubNotice(
          message: l10n.cart_price_changed,
          icon: LucideIcons.circle_alert,
        ),
      if (cart.hasItemIssues)
        HubNotice(
          message: l10n.cart_item_unavailable_notice,
          icon: LucideIcons.circle_alert,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeading)
          HubSectionHeading(
            title: l10n.cart_section_title,
            subtitle: venueName,
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(BarzRadii.full),
                border: Border.all(color: context.hubBorder),
              ),
              child: Text(
                l10n.cart_items(cart.items.length),
                style: context.hubMuted(12),
              ),
            ),
          ),
        if (!panel.editable) ...[
          _ReadOnlyNotice(
            checkin: checkin,
            venueName: venueName,
            onCheckin: onCheckin,
            onOpenCheckinMenu: onOpenCheckinMenu,
          ),
          const SizedBox(height: BarzSpacing.md),
        ] else
          for (final notice in notices) ...[
            notice,
            const SizedBox(height: BarzSpacing.md),
          ],
        for (final item in cart.items) ...[
          CartItemCard(
            key: ValueKey(item.menuItemId),
            item: item,
            unavailable: cart.isUnavailable(item),
            onQuantityChanged: panel.editable
                ? (quantity) => onQuantityChanged(item, quantity)
                : null,
          ),
          const SizedBox(height: 10),
        ],
        if (panel.editable) ...[
          _AddMoreButton(onPressed: onAddMore),
          const SizedBox(height: BarzSpacing.lg),
          CartExtras(notes: notes),
          if (state.activePromotions.isNotEmpty) ...[
            const SizedBox(height: 20),
            CartBenefits(
              promotions: state.activePromotions,
              selectedIds: state.selectedPromotionIds,
              onChanged: onPromotionsChanged,
            ),
          ],
        ],
      ],
    );
  }
}

class _AddMoreButton extends StatelessWidget {
  const _AddMoreButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      foregroundColor: context.dobarColors.labelPrimary,
      minimumSize: const Size(0, TouchTargets.comfortable),
      side: BorderSide(color: context.hubBorder),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BarzRadii.lg),
      ),
      textStyle: context.hubText(13, weight: FontWeight.w500),
    ),
    child: Row(
      children: [
        const SizedBox(width: 17),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.plus, size: 17),
              const SizedBox(width: BarzSpacing.sm),
              Flexible(
                child: Text(AppLocalizations.of(context)!.cart_add_more),
              ),
            ],
          ),
        ),
        const Icon(LucideIcons.chevron_right, size: 17),
      ],
    ),
  );
}

class _ReadOnlyNotice extends StatelessWidget {
  const _ReadOnlyNotice({
    required this.checkin,
    required this.venueName,
    required this.onCheckin,
    required this.onOpenCheckinMenu,
  });

  final CheckinModel? checkin;
  final String? venueName;
  final VoidCallback onCheckin;
  final VoidCallback onOpenCheckinMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final current = checkin?.barName;
    final venue = venueName;
    final message = current == null
        ? l10n.checkin_required_order
        : venue == null
        ? l10n.cart_other_venue_unnamed(current)
        : l10n.cart_other_venue(venue, current);
    return HubCard(
      radius: BarzRadii.lg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            emphasize(message, [
              ?venue,
              ?current,
            ], context.hubText(14, weight: FontWeight.w600)),
            style: context.hubText(14),
          ),
          const SizedBox(height: BarzSpacing.md),
          HubPrimaryButton(
            label: current == null || venue == null
                ? l10n.checkin_confirm
                : l10n.cart_checkin_at_venue(venue),
            onPressed: onCheckin,
          ),
          if (current != null)
            Center(
              child: HubTextLink(
                label: l10n.cart_menu_of(current),
                onPressed: onOpenCheckinMenu,
              ),
            ),
        ],
      ),
    );
  }
}
