import 'dart:async';

import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Keeps [ActiveOrderCubit] in step with the session and app lifecycle.
class ActiveOrderHost extends StatefulWidget {
  final ActiveOrderCubit cubit;
  final SessionBloc sessionBloc;
  final CartBloc cartBloc;
  final Widget child;

  const ActiveOrderHost({
    super.key,
    required this.cubit,
    required this.sessionBloc,
    required this.cartBloc,
    required this.child,
  });

  @override
  State<ActiveOrderHost> createState() => _ActiveOrderHostState();
}

class _ActiveOrderHostState extends State<ActiveOrderHost> {
  late final AppLifecycleListener _lifecycle;

  /// Order that changed while the cart was loading: that load may return the
  /// checkout as it was before the change.
  int? _changedWhileLoading;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refreshIfSignedIn);
    _onSession(widget.sessionBloc.state);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refreshIfSignedIn() {
    if (widget.sessionBloc.state is SessionReady) {
      unawaited(widget.cubit.refresh());
    }
  }

  void _onSession(SessionState state) {
    if (state is SessionReady) {
      unawaited(widget.cubit.refresh());
    } else if (state is SessionLoggedOut || state is SessionError) {
      unawaited(widget.cubit.reset());
    }
  }

  void _syncCart(ActiveOrderState state) {
    final cart = widget.cartBloc.state;
    if (cart is CartLoaded && cart.isLoading) {
      _changedWhileLoading = state.order?.id;
    } else if (cart is CheckoutSuccess &&
        cart.result.orderId == state.order?.id) {
      widget.cartBloc.add(const LoadCart());
    }
  }

  /// Reloads once when the load that overlapped an order change settles.
  void _onCart(CartState cart) {
    if (cart is CartLoaded && cart.isLoading) return;
    final changed = _changedWhileLoading;
    _changedWhileLoading = null;
    if (cart is CheckoutSuccess && cart.result.orderId == changed) {
      widget.cartBloc.add(const LoadCart());
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<SessionBloc, SessionState>(
          bloc: widget.sessionBloc,
          listenWhen: (prev, curr) => prev.runtimeType != curr.runtimeType,
          listener: (_, state) => _onSession(state),
        ),
        BlocListener<ActiveOrderCubit, ActiveOrderState>(
          bloc: widget.cubit,
          listenWhen: (prev, curr) =>
              prev.order?.id != curr.order?.id || prev.status != curr.status,
          listener: (_, state) => _syncCart(state),
        ),
        BlocListener<CartBloc, CartState>(
          bloc: widget.cartBloc,
          listener: (_, state) => _onCart(state),
        ),
      ],
      child: widget.child,
    );
  }
}
