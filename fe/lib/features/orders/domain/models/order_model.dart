import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/utils/api_date_time.dart';

class OrderItemModel {
  final int id;
  final int orderId;
  final int menuItemId;
  final String menuItemName;
  final int quantity;
  final double unitPrice;
  final double totalPrice;

  OrderItemModel({
    required this.id,
    required this.orderId,
    required this.menuItemId,
    required this.menuItemName,
    required this.quantity,
    required this.unitPrice,
    required this.totalPrice,
  });

  factory OrderItemModel.fromJson(Map<String, dynamic> json) {
    return OrderItemModel(
      id: json['id'],
      orderId: json['order_id'],
      menuItemId: json['menu_item_id'],
      menuItemName: json['menu_item_name'],
      quantity: json['quantity'],
      unitPrice: (json['unit_price'] as num).toDouble(),
      totalPrice: (json['total_price'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'order_id': orderId,
      'menu_item_id': menuItemId,
      'menu_item_name': menuItemName,
      'quantity': quantity,
      'unit_price': unitPrice,
      'total_price': totalPrice,
    };
  }
}

class OrderModel {
  final int id;
  final int userId;
  final int barId;
  final String? barName;
  final String status;
  final String orderType;
  final String paymentMethod;
  final String? paymentStatus;
  final double subtotal;
  final double tax;
  final double tip;
  final double deliveryFee;
  final double discount;
  final double totalPrice;
  final List<OrderItemModel> items;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? estimatedReadyTime;
  final List<StatusHistory>? statusHistory;

  OrderModel({
    required this.id,
    required this.userId,
    required this.barId,
    this.barName,
    required this.status,
    required this.orderType,
    required this.paymentMethod,
    this.paymentStatus,
    required this.subtotal,
    required this.tax,
    required this.tip,
    required this.deliveryFee,
    required this.discount,
    required this.totalPrice,
    required this.items,
    required this.createdAt,
    required this.updatedAt,
    this.estimatedReadyTime,
    this.statusHistory,
  });

  bool get isUnpaid =>
      const {'pending', 'failed'}.contains(paymentStatus?.toLowerCase()) &&
      OrderStatus.fromString(status) != OrderStatus.cancelled;

  factory OrderModel.fromJson(Map<String, dynamic> json) {
    return OrderModel(
      id: json['id'],
      userId: json['user_id'],
      barId: json['bar_id'],
      barName: json['bar_name'] as String?,
      status: json['status'],
      orderType: json['order_type'],
      paymentMethod: json['payment_method'],
      paymentStatus: json['payment_status'] as String?,
      subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0.0,
      tax: (json['tax'] as num?)?.toDouble() ?? 0.0,
      tip: (json['tip'] as num?)?.toDouble() ?? 0.0,
      deliveryFee: (json['delivery_fee'] as num?)?.toDouble() ?? 0.0,
      discount: (json['discount'] as num?)?.toDouble() ?? 0.0,
      totalPrice: (json['total_price'] as num?)?.toDouble() ?? 0.0,
      items:
          (json['items'] as List<dynamic>?)
              ?.map(
                (e) => OrderItemModel.fromJson(
                  Map<String, dynamic>.from(e as Map),
                ),
              )
              .toList() ??
          [],
      createdAt: parseApiDateTime(json['created_at']),
      updatedAt: parseApiDateTime(json['updated_at']),
      estimatedReadyTime: tryParseApiDateTime(json['estimated_ready_time']),
      // Malformed entries are skipped: history is informational and must
      // never prevent the order itself from loading.
      statusHistory: (json['status_history'] as List<dynamic>?)
          ?.whereType<Map<String, dynamic>>()
          .map(StatusHistory.tryFromJson)
          .whereType<StatusHistory>()
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'bar_id': barId,
      'bar_name': barName,
      'status': status,
      'order_type': orderType,
      'payment_method': paymentMethod,
      'payment_status': paymentStatus,
      'subtotal': subtotal,
      'tax': tax,
      'tip': tip,
      'delivery_fee': deliveryFee,
      'discount': discount,
      'total_price': totalPrice,
      'items': items.map((e) => e.toJson()).toList(),
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
      'estimated_ready_time': estimatedReadyTime?.toUtc().toIso8601String(),
    };
  }
}

class StatusHistory {
  final String status;

  /// Null for rows written before the backend stored transition times.
  final DateTime? timestamp;

  StatusHistory({required this.status, this.timestamp});

  /// Returns null when the entry has no status.
  static StatusHistory? tryFromJson(Map<String, dynamic> json) {
    final status = json['status'];
    if (status is! String || status.isEmpty) return null;
    return StatusHistory(
      status: status,
      timestamp: tryParseApiDateTime(json['timestamp']),
    );
  }
}

class PaginatedOrders {
  final List<OrderModel> orders;
  final String? nextCursor;
  final bool hasMore;

  PaginatedOrders({
    required this.orders,
    required this.hasMore,
    this.nextCursor,
  });

  factory PaginatedOrders.fromJson(Map<String, dynamic> json) {
    return PaginatedOrders(
      orders: (json['orders'] as List<dynamic>)
          .map((e) => OrderModel.fromJson(e))
          .toList(),
      nextCursor: json['next_cursor'] as String?,
      hasMore: json['has_more'] as bool? ?? false,
    );
  }
}
