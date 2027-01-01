import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/cart/presentation/widgets/cart_extras.dart';
import 'package:barz/features/cart/presentation/widgets/cart_item_card.dart';
import 'package:barz/features/cart/presentation/widgets/dashed_border.dart';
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
          isError: true,
          onRetry: onRetry,
        ),
      if (priceChanged) HubNotice(message: l10n.cart_price_changed),
      if (cart.hasItemIssues)
        HubNotice(message: l10n.cart_item_unavailable_notice),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeading)
          HubSectionHeading(
            title: l10n.cart_section_title,
            subtitle: venueName,
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(BarzRadii.full),
                border: Border.all(color: context.hubBorder),
              ),
              child: Text(
                l10n.cart_items(cart.items.length),
                style: context.hubMuted(10),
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
          const SizedBox(height: 15),
        ] else
          for (final notice in notices) ...[
            notice,
            const SizedBox(height: BarzSpacing.md),
          ],
        for (final (index, item) in cart.items.indexed) ...[
          if (index > 0) const SizedBox(height: 10),
          CartItemCard(
            key: ValueKey(item.menuItemId),
            item: item,
            unavailable: cart.isUnavailable(item),
            onQuantityChanged: panel.editable
                ? (quantity) => onQuantityChanged(item, quantity)
                : null,
          ),
        ],
        if (panel.editable) ...[
          const SizedBox(height: 12),
          _AddMoreButton(onPressed: onAddMore),
          const SizedBox(height: 18),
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
  Widget build(BuildContext context) => DashedBorder(
    color: context.hubBorder,
    radius: BarzRadii.lg,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: context.dobarColors.labelPrimary,
        minimumSize: const Size(0, TouchTargets.comfortable),
        padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.md),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BarzRadii.lg),
        ),
        textStyle: context.hubText(11, weight: FontWeight.w500),
      ).copyWith(side: context.hubSide()),
      child: Row(
        children: [
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(LucideIcons.plus, size: 17),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(AppLocalizations.of(context)!.cart_add_more),
                ),
              ],
            ),
          ),
          const Icon(LucideIcons.chevron_right, size: 17),
        ],
      ),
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
            ], context.hubText(12, weight: FontWeight.w500)),
            style: context.hubText(12),
          ),
          const SizedBox(height: 10),
          HubPrimaryButton(
            label: current == null || venue == null
                ? l10n.checkin_confirm
                : l10n.cart_checkin_at_venue(venue),
            onPressed: onCheckin,
          ),
          if (current != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: HubTextLink(
                label: l10n.cart_menu_of(current),
                onPressed: onOpenCheckinMenu,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
