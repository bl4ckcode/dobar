import 'dart:async';

import 'package:barz/core/error/failures.dart';
import 'package:barz/core/services/websocket/websocket_service.dart';
import 'package:barz/features/orders/domain/models/live_order_model.dart';
import 'package:barz/features/orders/domain/usecases/live_orders_usecases.dart';
import 'package:barz/features/orders/presentation/bloc/live_orders_bloc.dart';
import 'package:barz/features/orders/presentation/bloc/live_orders_event.dart';
import 'package:barz/features/orders/presentation/bloc/live_orders_state.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _GetOrders extends Mock implements GetLiveOrdersUseCase {}

class _UpdateStatus extends Mock implements UpdateLiveOrderStatusUseCase {}

class _Socket extends Mock implements WebSocketService {
  final incoming = StreamController<WebSocketMessage>.broadcast();
  WebSocketState current = WebSocketState.connected;

  _Socket() {
    when(() => messages).thenAnswer((_) => incoming.stream);
    when(() => stateStream).thenAnswer((_) => const Stream.empty());
    when(connect).thenAnswer((_) async {});
    when(disconnect).thenAnswer((_) async {});
  }

  @override
  WebSocketState get state => current;

  @override
  bool get isConnected => current == WebSocketState.connected;

  void push(Map<String, dynamic> json) =>
      incoming.add(WebSocketMessage.fromJson(json));
}

LiveOrderModel _order(int id, [String status = 'confirmed']) => LiveOrderModel(
  id: '$id',
  barId: 17,
  customerName: 'Ana',
  status: status,
  totalPrice: 10,
  createdAt: DateTime.now(),
);

void main() {
  late _GetOrders getOrders;
  late List<_Socket> sockets;
  late List<LiveOrderModel> server;

  setUp(() {
    getOrders = _GetOrders();
    sockets = [];
    server = [_order(1)];
    when(() => getOrders(17)).thenAnswer((_) async => Right([...server]));
  });

  LiveOrdersBloc build({
    Duration poll = const Duration(hours: 1),
    _UpdateStatus? update,
  }) {
    final bloc = LiveOrdersBloc(
      getLiveOrdersUseCase: getOrders,
      updateLiveOrderStatusUseCase: update ?? _UpdateStatus(),
      pollInterval: poll,
      socketFactory: (_) async {
        final socket = _Socket();
        sockets.add(socket);
        return socket;
      },
    );
    addTearDown(bloc.close);
    return bloc..add(const LiveOrdersEvent.loadOrders(17));
  }

  List<String> shown(LiveOrdersBloc bloc) => bloc.state.maybeMap(
    loaded: (s) => [for (final o in s.orders) '${o.id}:${o.status}'],
    orElse: () => [],
  );

  test('the events the backend sends refresh the queue', () async {
    final bloc = build();
    await pumpEventQueue();
    expect(shown(bloc), ['1:confirmed']);

    server = [_order(1), _order(2)];
    sockets.single.push({'type': 'new_order', 'order_id': 2, 'bar_id': 17});
    await pumpEventQueue();
    expect(shown(bloc), ['1:confirmed', '2:confirmed']);

    // Completed elsewhere: gone from the live queue, kept for its tab.
    server = [_order(2)];
    sockets.single.push({
      'type': 'order_update',
      'order_id': 1,
      'status': 'completed',
    });
    await pumpEventQueue();
    expect(shown(bloc), ['2:confirmed', '1:completed']);
  });

  test('a failed refresh does not discard the slower first load', () async {
    final first = Completer<Either<Failure, List<LiveOrderModel>>>();
    var reads = 0;
    when(() => getOrders(17)).thenAnswer(
      (_) async => ++reads == 1
          ? await first.future
          : Left(ServerFailure.unknown('offline')),
    );
    final bloc = build();
    await pumpEventQueue();
    sockets.single.push({'type': 'new_order', 'order_id': 2});
    await pumpEventQueue();
    // Nothing to keep on screen: an error, not an endless spinner.
    expect(
      bloc.state.maybeMap(error: (_) => true, orElse: () => false),
      isTrue,
    );

    first.complete(Right([_order(1)]));
    await pumpEventQueue();
    expect(shown(bloc), ['1:confirmed']);
  });

  test('a read started before a saved completion cannot undo it', () async {
    server = [_order(1, 'ready')];
    final update = _UpdateStatus();
    final saved = Completer<Either<Failure, LiveOrderModel>>();
    when(
      () => update(barId: 17, orderId: '1', newStatus: 'completed'),
    ).thenAnswer((_) => saved.future);
    final bloc = build(update: update);
    await pumpEventQueue();

    bloc.add(const LiveOrdersEvent.updateOrderStatus(17, '1', 'completed'));
    await pumpEventQueue();
    final slow = Completer<Either<Failure, List<LiveOrderModel>>>();
    when(() => getOrders(17)).thenAnswer((_) => slow.future);
    sockets.single.push({'type': 'new_order', 'order_id': 2});
    await pumpEventQueue();

    // From here on the live queue no longer lists the completed order.
    when(
      () => getOrders(17),
    ).thenAnswer((_) async => const Right(<LiveOrderModel>[]));
    saved.complete(Right(_order(1, 'completed')));
    await pumpEventQueue();
    slow.complete(Right([_order(1, 'ready')]));
    await pumpEventQueue();
    expect(shown(bloc), ['1:completed']);

    sockets.single.push({'type': 'order_update', 'order_id': 9});
    await pumpEventQueue();
    expect(shown(bloc), ['1:completed']);
  });

  test('polls, and replaces a socket that gave up', () async {
    final bloc = build(poll: const Duration(milliseconds: 20));
    await pumpEventQueue();
    sockets.single.current = WebSocketState.error;
    server = [_order(1), _order(3)];
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(shown(bloc), ['1:confirmed', '3:confirmed']);
    expect(sockets.length, 2);
    verify(sockets.first.disconnect).called(1);
  });
}
