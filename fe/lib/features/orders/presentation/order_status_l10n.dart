import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/l10n/app_localizations.dart';

/// Short status label (badges, the active-order shortcut).
String orderStatusLabel(AppLocalizations l10n, OrderStatus status) {
  switch (status) {
    case OrderStatus.pending:
      return l10n.order_status_pending;
    case OrderStatus.confirmed:
      return l10n.order_status_confirmed;
    case OrderStatus.preparing:
      return l10n.order_status_preparing;
    case OrderStatus.ready:
      return l10n.order_status_ready;
    case OrderStatus.completed:
      return l10n.order_status_completed;
    case OrderStatus.cancelled:
      return l10n.order_status_cancelled;
  }
}

/// Sentence telling the customer their order moved to [status].
String orderStatusNotificationText(AppLocalizations l10n, OrderStatus status) {
  switch (status) {
    case OrderStatus.pending:
      return l10n.order_status_pending;
    case OrderStatus.confirmed:
      return l10n.notification_order_confirmed;
    case OrderStatus.preparing:
      return l10n.notification_order_preparing;
    case OrderStatus.ready:
      return l10n.notification_order_ready;
    case OrderStatus.completed:
      return l10n.notification_order_completed;
    case OrderStatus.cancelled:
      return l10n.notification_order_cancelled;
  }
}
