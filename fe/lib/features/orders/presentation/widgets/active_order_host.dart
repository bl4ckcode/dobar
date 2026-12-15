import 'dart:async';

import 'package:barz/core/router/app_router.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/order_status_l10n.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Keeps [ActiveOrderCubit] in step with the session and app lifecycle, and
/// tells the customer about status changes of their active order on any
/// screen. Place it inside `MaterialApp.builder` (below the ScaffoldMessenger).
class ActiveOrderHost extends StatefulWidget {
  final ActiveOrderCubit cubit;
  final SessionBloc sessionBloc;
  final Widget child;

  const ActiveOrderHost({
    super.key,
    required this.cubit,
    required this.sessionBloc,
    required this.child,
  });

  @override
  State<ActiveOrderHost> createState() => _ActiveOrderHostState();
}

class _ActiveOrderHostState extends State<ActiveOrderHost> {
  late final AppLifecycleListener _lifecycle;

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

  void _notify(BuildContext context, ActiveOrderChange change) {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (l10n == null || messenger == null) return;
    final onTrackingPage = _currentPath() == '/order/${change.orderId}';
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Text(change.to.emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      orderStatusNotificationText(l10n, change.to),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (change.to == OrderStatus.ready)
                      Text(
                        l10n.order_ready_description,
                        style: const TextStyle(fontSize: 12),
                      ),
                  ],
                ),
              ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
          action: onTrackingPage
              ? null
              : SnackBarAction(
                  label: l10n.order_view,
                  onPressed: () => appRouter.push(
                    AppRoute.order.path.replaceFirst(
                      ':orderId',
                      '${change.orderId}',
                    ),
                  ),
                ),
        ),
      );
  }

  String? _currentPath() {
    try {
      return appRouter.routerDelegate.currentConfiguration.uri.path;
    } catch (_) {
      return null;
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
              curr.lastChange != null && prev.lastChange != curr.lastChange,
          listener: (context, state) => _notify(context, state.lastChange!),
        ),
      ],
      child: widget.child,
    );
  }
}
