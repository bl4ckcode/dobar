import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/order_status_l10n.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

IconData orderStatusIcon(OrderStatus status) => switch (status) {
  OrderStatus.pending => LucideIcons.clock,
  OrderStatus.confirmed => LucideIcons.check,
  OrderStatus.preparing => LucideIcons.chef_hat,
  OrderStatus.ready => LucideIcons.package_check,
  OrderStatus.completed => LucideIcons.check,
  OrderStatus.cancelled => LucideIcons.x,
};

Color orderStatusAccent(BuildContext context, OrderStatus status) =>
    switch (status) {
      OrderStatus.ready => context.isDark ? pixGreen : pixGreenDark,
      OrderStatus.completed => context.isDark ? pixGreen : pixGreenDark,
      OrderStatus.cancelled => Theme.of(context).colorScheme.error,
      _ =>
        context.isDark
            ? context.dobarColors.buttonPrimary
            : context.dobarColors.labelPrimary,
    };

Color orderStatusTint(BuildContext context, OrderStatus status) =>
    switch (status) {
      OrderStatus.ready ||
      OrderStatus.completed ||
      OrderStatus.cancelled => orderStatusAccent(context, status),
      _ => context.dobarColors.buttonPrimary,
    };

int orderStatusStep(OrderStatus status) => switch (status) {
  OrderStatus.pending || OrderStatus.confirmed => 1,
  OrderStatus.preparing => 2,
  OrderStatus.ready => 3,
  OrderStatus.completed => 4,
  OrderStatus.cancelled => 0,
};

String orderStatusDescription(AppLocalizations l10n, OrderStatus status) =>
    switch (status) {
      OrderStatus.pending => l10n.order_pending_received,
      OrderStatus.ready => l10n.order_ready_description,
      _ => orderStatusNotificationText(l10n, status),
    };

String orderTitle(AppLocalizations l10n, OrderModel order) {
  final venue = order.barName?.trim() ?? '';
  return venue.isEmpty ? l10n.order_number(order.id) : venue;
}

String summarizeItems(Iterable<({int quantity, String name})> items) {
  final shown = items
      .take(2)
      .map((item) => '${item.quantity}× ${item.name}')
      .join(', ');
  final hidden = items.length - 2;
  return hidden > 0 ? '$shown +$hidden' : shown;
}

String orderItemsSummary(OrderModel order) => summarizeItems(
  order.items.map((item) => (quantity: item.quantity, name: item.menuItemName)),
);
