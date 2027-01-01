import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/utils/money.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/orders/presentation/order_status_l10n.dart';
import 'package:barz/features/orders/presentation/widgets/order_status_style.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:intl/intl.dart';

class RecentOrdersSection extends StatelessWidget {
  const RecentOrdersSection({
    super.key,
    required this.orders,
    required this.onOpen,
    required this.onSeeAll,
  });

  final List<TrackedOrder> orders;
  final ValueChanged<int> onOpen;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HubSectionHeading(
          title: l10n.orders_recent,
          trailing: HubTextLink(
            label: l10n.orders_see_all,
            trailing: LucideIcons.arrow_up_right,
            onPressed: onSeeAll,
          ),
        ),
        OrderRows(orders: orders, onOpen: onOpen),
      ],
    );
  }
}

class OrderRows extends StatelessWidget {
  const OrderRows({super.key, required this.orders, required this.onOpen});

  final List<TrackedOrder> orders;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) => HubCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (final (index, entry) in orders.indexed) ...[
          if (index > 0) Divider(height: 1, color: context.hubBorder),
          OrderRow(entry: entry, onTap: () => onOpen(entry.order.id)),
        ],
      ],
    ),
  );
}

class OrderRow extends StatelessWidget {
  const OrderRow({super.key, required this.entry, required this.onTap});

  final TrackedOrder entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final order = entry.order;
    final locale = Localizations.localeOf(context).toString();
    final created = order.createdAt.toLocal();
    final summary = orderItemsSummary(order);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 17),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 35,
              height: 35,
              decoration: BoxDecoration(
                color: context.hubFill,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                LucideIcons.shopping_bag,
                size: 19,
                color: colors.labelSecondary,
              ),
            ),
            const SizedBox(width: BarzSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          orderTitle(l10n, order),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.hubHeading(13),
                        ),
                      ),
                      Icon(
                        LucideIcons.chevron_right,
                        size: 16,
                        color: colors.labelSecondary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${DateFormat.MMMd(locale).format(created)}, '
                    '${DateFormat.Hm(locale).format(created)}',
                    style: context.hubMuted(9),
                  ),
                  if (summary.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      summary,
                      maxLines: context.hubLargeText ? null : 1,
                      overflow: context.hubLargeText
                          ? null
                          : TextOverflow.ellipsis,
                      style: context.hubMuted(10),
                    ),
                  ],
                  const SizedBox(height: 11),
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: BarzSpacing.sm,
                      runSpacing: BarzSpacing.xs,
                      children: [
                        Text(
                          formatBrl(order.totalPrice),
                          style: context.hubText(12, weight: FontWeight.w700),
                        ),
                        OrderStatusPill(status: entry.status),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class OrderStatusPill extends StatelessWidget {
  const OrderStatusPill({super.key, required this.status});

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final accent = orderStatusAccent(context, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: orderStatusTint(context, status).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(BarzRadii.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(orderStatusIcon(status), size: 12, color: accent),
          const SizedBox(width: BarzSpacing.xs),
          Flexible(
            child: Text(
              orderStatusLabel(AppLocalizations.of(context)!, status),
              style: context.hubText(9, color: accent),
            ),
          ),
        ],
      ),
    );
  }
}
