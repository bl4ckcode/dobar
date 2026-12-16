import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/widgets/tracking_surfaces.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:intl/intl.dart';

/// Receipt of the order: items, how it was paid and the total.
class OrderSummaryCard extends StatelessWidget {
  final OrderModel order;

  const OrderSummaryCard({super.key, required this.order});

  String _paymentLine(AppLocalizations l10n) {
    switch (order.paymentStatus) {
      case 'paid':
        final method = order.paymentMethod.toLowerCase() == 'pix'
            ? 'PIX'
            : l10n.order_method_card;
        return l10n.order_paid_via(method);
      case 'failed':
        return l10n.order_payment_failed;
      default:
        return l10n.order_payment_pending;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = TrackingStyle.of(context);
    final money = NumberFormat.currency(
      locale: l10n.localeName,
      name: 'BRL',
      symbol: r'R$',
      decimalDigits: 2,
    );
    final items = order.items;
    final wide = MediaQuery.sizeOf(context).width >= 768;

    return GlassPanel(
      elevated: true,
      padding: EdgeInsets.all(wide ? 24 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: barzGold.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.clipboard_list,
                  size: 16,
                  color: barzGold,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.order_your_order,
                      style: TrackingStyle.display(color: style.foreground),
                    ),
                    Text(
                      l10n.order_items_count(items.length),
                      style: TextStyle(
                        fontSize: 12,
                        color: style.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              Text(l10n.order_receipt.toUpperCase(), style: style.caption()),
            ],
          ),
          const SizedBox(height: 20),
          for (var i = 0; i < items.length; i++)
            _ItemRow(
              item: items[i],
              money: money,
              style: style,
              l10n: l10n,
              showDivider: i < items.length - 1,
            ).entrance(
              context,
              delay: Duration(milliseconds: 350 + 80 * i),
              duration: const Duration(milliseconds: 400),
              dy: 0,
              dx: -8,
            ),
          const SizedBox(height: 20),
          CustomPaint(
            painter: _DashedLinePainter(color: style.border),
            child: const SizedBox(height: 1, width: double.infinity),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Icon(LucideIcons.receipt, size: 14, color: style.mutedForeground),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _paymentLine(l10n),
                  style: TextStyle(
                    fontSize: 12,
                    color: order.paymentStatus == 'failed'
                        ? errorRed
                        : style.mutedForeground,
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(l10n.order_total.toUpperCase(), style: style.caption()),
                  const SizedBox(height: 2),
                  Text(
                    money.format(order.totalPrice),
                    style: TrackingStyle.display(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: barzGold,
                      height: 1,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final OrderItemModel item;
  final NumberFormat money;
  final TrackingStyle style;
  final AppLocalizations l10n;
  final bool showDivider;

  const _ItemRow({
    required this.item,
    required this.money,
    required this.style,
    required this.l10n,
    required this.showDivider,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: showDivider
            ? Border(
                bottom: BorderSide(color: style.border.withValues(alpha: 0.5)),
              )
            : null,
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: style.muted,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '${item.quantity}×',
              style: TrackingStyle.display(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: style.foreground,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.menuItemName,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: style.foreground,
                  ),
                ),
                Text(
                  l10n.order_item_unit_price(money.format(item.unitPrice)),
                  style: TextStyle(fontSize: 12, color: style.mutedForeground),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            money.format(item.totalPrice),
            style: TrackingStyle.display(fontSize: 14, color: style.foreground),
          ),
        ],
      ),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  final Color color;

  const _DashedLinePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    const dash = 4.0;
    const gap = 3.0;
    for (var x = 0.0; x < size.width; x += dash + gap) {
      canvas.drawLine(Offset(x, 0), Offset(x + dash, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}
