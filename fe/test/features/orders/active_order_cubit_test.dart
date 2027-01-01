import 'dart:async';

import 'package:barz/core/network/error/failures.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/services/websocket/websocket_service.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/domain/usecases/order_usecase.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockOrderUsecase extends Mock implements OrderUsecase {}

class FakeStatusSource implements OrderStatusSource {
  final updates = StreamController<OrderStatusUpdate>.broadcast();
  final connection = StreamController<WebSocketState>.broadcast();
  bool started = false;
  bool stopped = false;
  bool connected = false;

  void connect() {
    connected = true;
    connection.add(WebSocketState.connected);
  }

  void disconnect() {
    connected = false;
    connection.add(WebSocketState.reconnecting);
  }

  void push(int orderId, OrderStatus status) => updates.add(
    OrderStatusUpdate(
      orderId: orderId,
      status: status,
      timestamp: DateTime.now(),
    ),
  );

  @override
  Stream<OrderStatusUpdate> get statusUpdates => updates.stream;

  @override
  Stream<WebSocketState> get connectionState => connection.stream;

  @override
  bool get isConnected => connected;

  @override
  Future<void> startTracking() async => started = true;

  @override
  Future<void> stopTracking() async => stopped = true;
}

final now = DateTime(2026, 12, 14, 12);

OrderModel order({
  int id = 1390,
  String status = 'preparing',
  String? paymentStatus = 'paid',
  Duration age = const Duration(minutes: 7),
}) => OrderModel(
  id: id,
  userId: 8,
  barId: 17,
  barName: 'Lapa Lounge Bar',
  status: status,
  orderType: 'dine_in',
  paymentMethod: 'card',
  paymentStatus: paymentStatus,
  subtotal: 0,
  tax: 0,
  tip: 0,
  deliveryFee: 0,
  discount: 0,
  totalPrice: 28.59,
  items: const [],
  createdAt: now.subtract(age),
  updatedAt: now,
);

PaginatedOrders page(List<OrderModel> orders) =>
    PaginatedOrders(orders: orders, hasMore: false);

void main() {
  late MockOrderUsecase usecase;
  late List<FakeStatusSource> sources;
  late ActiveOrderCubit cubit;

  ActiveOrderCubit build({Duration poll = const Duration(milliseconds: 20)}) =>
      ActiveOrderCubit(
        orderUsecase: usecase,
        pollInterval: poll,
        now: () => now,
        sourceFactory: (orderId) async {
          final source = FakeStatusSource();
          sources.add(source);
          return source;
        },
      );

  setUp(() {
    usecase = MockOrderUsecase();
    sources = [];
    cubit = build(poll: const Duration(hours: 1));
  });

  tearDown(() => cubit.close());

  group('isActiveOrder', () {
    test('in-progress, recent orders are active', () {
      for (final status in ['confirmed', 'preparing', 'ready']) {
        expect(
          cubit.isActiveOrder(order(status: status)),
          isTrue,
          reason: status,
        );
      }
    });

    test('pending counts only once paid', () {
      expect(cubit.isActiveOrder(order(status: 'pending')), isTrue);
      expect(
        cubit.isActiveOrder(order(status: 'pending', paymentStatus: 'pending')),
        isFalse,
      );
    });

    test('finished and old orders are not active', () {
      expect(cubit.isActiveOrder(order(status: 'completed')), isFalse);
      expect(cubit.isActiveOrder(order(status: 'cancelled')), isFalse);
      expect(
        cubit.isActiveOrder(order(age: const Duration(hours: 13))),
        isFalse,
      );
    });
  });

  test('refresh picks the newest active order and watches it live', () async {
    when(() => usecase.getMyOrders(limit: 10)).thenAnswer(
      (_) async => Right(
        page([
          order(id: 1391, status: 'pending', paymentStatus: 'pending'),
          order(id: 1390, status: 'preparing'),
          order(id: 1389, status: 'ready'),
        ]),
      ),
    );

    when(
      () => usecase.getOrder(1390),
    ).thenAnswer((_) async => Right(order(status: 'preparing')));

    await cubit.refresh();
    await pumpEventQueue();

    expect(cubit.state.order?.id, 1390);
    expect(cubit.state.status, OrderStatus.preparing);
    expect(cubit.state.hasActiveOrder, isTrue);
    expect(sources.single.started, isTrue);

    sources.single.connect();
    await pumpEventQueue();
    expect(cubit.state.isLive, isTrue);
  });

  test('a live status change is reported once', () async {
    when(
      () => usecase.getOrder(1390),
    ).thenAnswer((_) async => Right(order(status: 'preparing')));
    cubit.trackOrder(order(status: 'preparing'));
    await pumpEventQueue();

    sources.single.push(1390, OrderStatus.ready);
    sources.single.push(1390, OrderStatus.ready);
    await pumpEventQueue();

    expect(cubit.state.unseenUpdates, 1);
    expect(cubit.state.status, OrderStatus.ready);
  });

  test('stale reads never move the status backwards', () async {
    cubit.trackOrder(order(status: 'preparing'));
    await pumpEventQueue();
    sources.single.push(1390, OrderStatus.ready);
    await pumpEventQueue();

    cubit.trackOrder(order(status: 'preparing')); // e.g. a slow timeline reply
    expect(cubit.state.status, OrderStatus.ready);
  });

  test('polls while the socket is down and stops when finished', () async {
    cubit = build();
    var polls = 0;
    when(() => usecase.getOrder(1390)).thenAnswer((_) async {
      polls++;
      return Right(order(status: polls >= 2 ? 'completed' : 'preparing'));
    });

    cubit.trackOrder(order(status: 'preparing'));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(cubit.state.status, OrderStatus.completed);
    expect(cubit.state.unseenUpdates, 1);
    expect(cubit.state.hasActiveOrder, isFalse);
    expect(sources.single.stopped, isTrue);
    final pollsWhenDone = polls;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(polls, pollsWhenDone, reason: 'no polling after a terminal status');
  });

  test('does not poll while the socket is connected', () async {
    cubit = build();
    var polls = 0;
    when(() => usecase.getOrder(1390)).thenAnswer((_) async {
      polls++;
      return Right(order(status: 'preparing'));
    });

    cubit.trackOrder(order(status: 'preparing'));
    await pumpEventQueue();
    sources.single.connect(); // one catch-up read on connect
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(polls, 1);
  });

  test('tracking another order closes the previous feed', () async {
    cubit.trackOrder(order(id: 1));
    await pumpEventQueue();
    cubit.trackOrder(order(id: 2));
    await pumpEventQueue();

    expect(sources.first.stopped, isTrue);
    expect(cubit.state.order?.id, 2);

    sources.first.push(1, OrderStatus.ready);
    await pumpEventQueue();
    expect(cubit.state.status, OrderStatus.preparing);
  });

  test('reset forgets the order (logout)', () async {
    cubit.trackOrder(order());
    await pumpEventQueue();
    await cubit.reset();

    expect(cubit.state.order, isNull);
    expect(sources.single.stopped, isTrue);
  });

  test('a delivered order stays on the badge until it is seen', () async {
    when(
      () => usecase.getMyOrders(limit: 10),
    ).thenAnswer((_) async => Right(page([order(status: 'completed')])));
    cubit.trackOrder(order(status: 'preparing'));
    await pumpEventQueue();
    sources.single.push(1390, OrderStatus.ready);
    sources.single.push(1390, OrderStatus.completed);
    await pumpEventQueue();

    expect(cubit.state.unseenUpdates, 2);
    await cubit.refresh();
    expect(cubit.state.showsBadge, isTrue);

    cubit.markSeen(1);
    expect(cubit.state.unseenUpdates, 2);
    cubit.markSeen(1390);
    expect(cubit.state.showsBadge, isFalse);
    await cubit.refresh();
    expect(cubit.state.order, isNull);
  });

  test('a finished order yields to an older one only once seen', () async {
    when(() => usecase.getMyOrders(limit: 10)).thenAnswer(
      (_) async => Right(
        page([
          order(id: 1390, status: 'completed'),
          order(id: 1389, status: 'preparing'),
        ]),
      ),
    );
    cubit.trackOrder(order(status: 'preparing'));
    await pumpEventQueue();

    // The list, not the socket, is first to report the delivery.
    await cubit.refresh();
    expect(cubit.state.order?.id, 1390);
    expect(cubit.state.status, OrderStatus.completed);
    expect(cubit.state.unseenUpdates, 1);

    cubit.markSeen(1390);
    await pumpEventQueue();
    expect(cubit.state.order?.id, 1389);
  });

  test('refresh failures keep the current state', () async {
    cubit.trackOrder(order());
    await pumpEventQueue();
    when(
      () => usecase.getMyOrders(limit: 10),
    ).thenAnswer((_) async => const Left(ServerFailure('offline', null)));

    await cubit.refresh();

    expect(cubit.state.order?.id, 1390);
  });
}
