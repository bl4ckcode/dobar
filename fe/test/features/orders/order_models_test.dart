import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/utils/api_date_time.dart';
import 'package:barz/features/bars/domain/models/dashboard_models.dart';
import 'package:barz/features/orders/domain/models/live_order_model.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> timelineJson({List<Map<String, dynamic>>? history}) => {
  'id': 1390,
  'user_id': 8,
  'bar_id': 17,
  'bar_name': 'Lapa Lounge Bar',
  'status': 'preparing',
  'order_type': 'dine_in',
  'payment_method': 'card',
  'payment_status': 'paid',
  'total_price': 28.59,
  'items': [],
  'created_at': '2026-12-14T14:37:02.123456',
  'updated_at': '2026-12-14T14:40:00',
  'status_history':
      history ??
      [
        {'id': 1, 'order_id': 1390, 'status': 'pending', 'timestamp': null},
        {
          'id': 2,
          'order_id': 1390,
          'status': 'preparing',
          'timestamp': '2026-12-14T14:40:00',
        },
      ],
};

void main() {
  group('parseApiDateTime', () {
    test('reads an offset-less backend timestamp as UTC', () {
      final parsed = parseApiDateTime('2026-12-14T14:37:02.123456');
      expect(parsed.toUtc(), DateTime.utc(2026, 12, 14, 14, 37, 2, 123, 456));
      expect(parsed.isUtc, isFalse, reason: 'returned in local time');
    });

    test('keeps an explicit offset', () {
      expect(
        parseApiDateTime('2026-12-14T11:37:02-03:00').toUtc(),
        DateTime.utc(2026, 12, 14, 14, 37, 2),
      );
      expect(
        parseApiDateTime('2026-12-14T14:37:02Z').toUtc(),
        DateTime.utc(2026, 12, 14, 14, 37, 2),
      );
      expect(
        parseApiDateTime('2026-12-14T14:37:02+00:00').toUtc(),
        DateTime.utc(2026, 12, 14, 14, 37, 2),
      );
    });

    test('a just-created order is not in the future', () {
      final nowUtc = DateTime.now().toUtc();
      final wire = nowUtc.toIso8601String().replaceAll('Z', '');
      final age = DateTime.now().difference(parseApiDateTime(wire));
      expect(age.inSeconds.abs(), lessThan(5));
    });

    test('tolerates missing and invalid values', () {
      expect(tryParseApiDateTime(null), isNull);
      expect(tryParseApiDateTime(''), isNull);
      expect(tryParseApiDateTime('not a date'), isNull);
      expect(tryParseApiDateTime(42), isNull);
      expect(() => parseApiDateTime(null), throwsFormatException);
    });
  });

  group('OrderModel timeline', () {
    test('reads order items restored as dynamically typed maps', () {
      final order = OrderModel.fromJson({
        ...timelineJson(),
        'items': [
          <dynamic, dynamic>{
            'id': 1,
            'order_id': 1390,
            'menu_item_id': 42,
            'menu_item_name': 'Drink',
            'quantity': 2,
            'unit_price': 10,
            'total_price': 20,
          },
        ],
      });

      expect(order.items.single.menuItemName, 'Drink');
      expect(order.items.single.quantity, 2);
      expect(order.items.single.totalPrice, 20.0);
    });

    test('parses history rows whose timestamp is null', () {
      final order = OrderModel.fromJson(timelineJson());

      expect(order.statusHistory!.map((h) => h.status), [
        'pending',
        'preparing',
      ]);
      expect(order.statusHistory!.first.timestamp, isNull);
      expect(
        order.statusHistory!.last.timestamp!.toUtc(),
        DateTime.utc(2026, 12, 14, 14, 40),
      );
      expect(order.barName, 'Lapa Lounge Bar');
      expect(order.paymentStatus, 'paid');
      expect(
        order.createdAt.toUtc(),
        DateTime.utc(2026, 12, 14, 14, 37, 2, 123, 456),
      );
    });

    test('skips history rows without a status', () {
      final order = OrderModel.fromJson(
        timelineJson(
          history: [
            {'id': 1, 'status': null, 'timestamp': null},
            {'id': 2, 'status': 'pending', 'timestamp': '2026-12-14T14:37:02'},
          ],
        ),
      );
      expect(order.statusHistory!.single.status, 'pending');
    });

    test('round-trips through toJson without shifting time', () {
      final order = OrderModel.fromJson(timelineJson());
      final again = OrderModel.fromJson(order.toJson());
      expect(again.createdAt, order.createdAt);
      expect(again.paymentStatus, 'paid');
    });
  });

  test('cashier and dashboard orders read creation time as UTC', () {
    final created = DateTime.now().toUtc().subtract(const Duration(minutes: 7));
    final wire = created.toIso8601String().replaceAll('Z', '');

    final live = LiveOrderModel.fromJson({
      'id': 1390,
      'status': 'confirmed',
      'created_at': wire,
      'items': [],
    });
    final recent = RecentOrder.fromJson({'id': 1390, 'created_at': wire});

    for (final createdAt in [live.createdAt, recent.createdAt]) {
      expect(DateTime.now().difference(createdAt).inMinutes, 7);
    }
  });

  test('legacy status values map compatibly (C11-AC03)', () {
    expect(OrderStatus.fromString('done'), OrderStatus.completed);
    expect(OrderStatus.fromString('Delivered'), OrderStatus.completed);
    expect(OrderStatus.fromString('canceled'), OrderStatus.cancelled);
    expect(OrderStatus.fromString('confirmed'), OrderStatus.confirmed);
    expect(OrderStatus.fromString('PREPARING'), OrderStatus.preparing);
    expect(OrderStatus.fromString('something-new'), OrderStatus.pending);
  });
}
