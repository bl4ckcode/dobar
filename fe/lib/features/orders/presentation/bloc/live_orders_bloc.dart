import 'dart:async';
import 'package:barz/core/services/websocket/websocket_service.dart';
import 'package:barz/features/orders/domain/models/live_order_model.dart';
import 'package:barz/features/orders/domain/usecases/live_orders_usecases.dart';
import 'package:barz/features/orders/presentation/bloc/live_orders_event.dart';
import 'package:barz/features/orders/presentation/bloc/live_orders_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Opens the order socket of [barId] with the current access token.
typedef BarSocketFactory = Future<WebSocketService> Function(int barId);

/// The venue's order queue.
///
/// The socket only signals that something changed (`/ws/bar/{id}/orders`);
/// orders are always read from `GET /bars/{id}/orders/live`, which is also
/// polled in case a signal is lost.
class LiveOrdersBloc extends Bloc<LiveOrdersEvent, LiveOrdersState> {
  final GetLiveOrdersUseCase getLiveOrdersUseCase;
  final UpdateLiveOrderStatusUseCase updateLiveOrderStatusUseCase;
  final BarSocketFactory socketFactory;
  final Duration pollInterval;

  /// The server sends a heartbeat every 30 s; silence this long means the
  /// connection is dead even if it still looks open.
  final Duration staleAfter;
  final DateTime Function() _now;

  /// Internal event type: re-read the queue without a loading spinner.
  static const _refresh = 'refresh';
  static const _changes = {
    'new_order',
    'order_update',
    'payment_status_update',
    _refresh,
  };

  /// Whether the socket is connected.
  final ValueNotifier<bool> isLive = ValueNotifier(false);

  WebSocketService? _socket;
  StreamSubscription<WebSocketMessage>? _messagesSub;
  StreamSubscription<WebSocketState>? _stateSub;
  Timer? _pollTimer;
  DateTime? _lastHeard;
  int? _barId;
  int _socketGeneration = 0;
  int _reads = 0;

  /// Reads up to this one are obsolete. A failed silent refresh does not
  /// advance it, so it cannot discard a slower read that succeeds.
  int _settled = 0;

  LiveOrdersBloc({
    required this.getLiveOrdersUseCase,
    required this.updateLiveOrderStatusUseCase,
    required this.socketFactory,
    this.pollInterval = const Duration(seconds: 30),
    this.staleAfter = const Duration(seconds: 90),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const LiveOrdersState.initial()) {
    on<LiveOrdersEvent>((event, emit) async {
      await event.map(
        loadOrders: (e) => _onLoadOrders(e.barId, emit),
        updateOrderStatus: (e) =>
            _onUpdateOrderStatus(e.barId, e.orderId, e.newStatus, emit),
        receiveWebSocketEvent: (e) =>
            _onReceiveWebSocketEvent(e.eventType, e.data, emit),
      );
    });
  }

  Future<void> _onLoadOrders(int barId, Emitter<LiveOrdersState> emit) async {
    if (barId != _barId) {
      _barId = barId;
      unawaited(_openSocket(barId));
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(pollInterval, (_) => _onPoll());
    }
    emit(const LiveOrdersState.loading());
    _settled = _reads; // earlier reads may be for another bar
    final read = ++_reads;
    final result = await getLiveOrdersUseCase(barId);
    if (read <= _settled) return;
    _settled = read;
    result.fold(
      (failure) => emit(
        LiveOrdersState.error(failure.message ?? 'Failed to load orders'),
      ),
      (orders) => emit(LiveOrdersState.loaded(orders)),
    );
  }

  /// Re-reads the queue, keeping what is on screen if the request fails.
  Future<void> _reload(Emitter<LiveOrdersState> emit) async {
    final barId = _barId;
    if (barId == null) return;
    final read = ++_reads;
    final result = await getLiveOrdersUseCase(barId);
    if (read <= _settled) return;
    result.fold(
      (failure) {
        // With nothing on screen to keep, say so instead of spinning forever.
        if (state.maybeMap(loaded: (_) => false, orElse: () => true)) {
          emit(
            LiveOrdersState.error(failure.message ?? 'Failed to load orders'),
          );
        }
      },
      (orders) {
        _settled = read;
        // The live queue omits completed orders; keep the ones already on
        // screen for the "completed" tab.
        final ids = {for (final order in orders) order.id};
        final done = _orders.where(
          (order) =>
              order.barId == barId &&
              order.status == 'completed' &&
              !ids.contains(order.id),
        );
        emit(LiveOrdersState.loaded([...orders, ...done]));
      },
    );
  }

  List<LiveOrderModel> get _orders =>
      state.maybeMap(loaded: (s) => s.orders, orElse: () => const []);

  List<LiveOrderModel> _withStatus(String orderId, String status) => [
    for (final order in _orders)
      order.id == orderId ? order.copyWith(status: status) : order,
  ];

  Future<void> _onUpdateOrderStatus(
    int barId,
    String orderId,
    String newStatus,
    Emitter<LiveOrdersState> emit,
  ) async {
    final previous = _orders.where((order) => order.id == orderId).firstOrNull;
    if (previous == null) return;

    // Optimistic Update
    emit(LiveOrdersState.loaded(_withStatus(orderId, newStatus)));

    final result = await updateLiveOrderStatusUseCase(
      barId: barId,
      orderId: orderId,
      newStatus: newStatus,
    );

    // Other orders may have arrived meanwhile: change only this one.
    result.fold((failure) {
      final reverted = _withStatus(orderId, previous.status);
      emit(LiveOrdersState.error(failure.message ?? 'Failed to update status'));
      emit(LiveOrdersState.loaded(reverted));
    }, (updated) => _onStatusSaved(barId, updated, emit));
  }

  void _onStatusSaved(
    int barId,
    LiveOrderModel updated,
    Emitter<LiveOrdersState> emit,
  ) {
    if (barId != _barId) return;
    _settled = _reads; // reads started before this answer may predate it
    if (state.maybeMap(loaded: (_) => true, orElse: () => false)) {
      // From the typed getter: the state's own list is dynamic.
      final listed = _orders.any((order) => order.id == updated.id);
      emit(
        LiveOrdersState.loaded([
          for (final order in _orders) order.id == updated.id ? updated : order,
          // An overlapping read may already have dropped it.
          if (!listed) updated,
        ]),
      );
    }
    _requestRefresh(); // replaces whatever was just made obsolete
  }

  Future<void> _onReceiveWebSocketEvent(
    String eventType,
    Map<String, dynamic> data,
    Emitter<LiveOrdersState> emit,
  ) async {
    if (!_changes.contains(eventType)) return;
    // Show a status change at once (e.g. made on another terminal).
    if (eventType == 'order_update' && data['status'] is String) {
      final updated = _withStatus('${data['order_id']}', data['status']);
      if (updated.isNotEmpty) emit(LiveOrdersState.loaded(updated));
    }
    await _reload(emit);
  }

  void _requestRefresh() {
    if (!isClosed) {
      add(const LiveOrdersEvent.receiveWebSocketEvent(_refresh, {}));
    }
  }

  void _onPoll() {
    final socket = _socket;
    final silent =
        socket != null &&
        socket.isConnected &&
        _now().difference(_lastHeard!) > staleAfter;
    // A socket that gave up retrying (or hung) is replaced, which also picks
    // up a refreshed access token.
    if (socket == null || silent || socket.state == WebSocketState.error) {
      unawaited(_openSocket(_barId!));
    }
    _requestRefresh();
  }

  Future<void> _openSocket(int barId) async {
    final generation = ++_socketGeneration;
    _closeSocket();
    final socket = await socketFactory(barId);
    if (isClosed || generation != _socketGeneration) {
      await socket.disconnect();
      return;
    }
    _socket = socket;
    _lastHeard = _now();
    _messagesSub = socket.messages.listen((message) {
      _lastHeard = _now();
      add(LiveOrdersEvent.receiveWebSocketEvent(message.type, message.data));
    });
    _stateSub = socket.stateStream.listen((connection) {
      isLive.value = connection == WebSocketState.connected;
      if (isLive.value) {
        _lastHeard = _now();
        _requestRefresh(); // catch up on anything missed while disconnected
      }
    });
    await socket.connect();
  }

  void _closeSocket() {
    _messagesSub?.cancel();
    _stateSub?.cancel();
    final socket = _socket;
    _socket = null;
    isLive.value = false;
    if (socket != null) unawaited(socket.disconnect());
  }

  @override
  Future<void> close() {
    _socketGeneration++;
    _pollTimer?.cancel();
    _closeSocket();
    return super.close();
  }
}
