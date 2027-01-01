import 'package:barz/core/router/app_routes.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class ActiveOrderBanner extends StatelessWidget {
  final ActiveOrderCubit cubit;

  const ActiveOrderBanner({super.key, required this.cubit});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ActiveOrderCubit, ActiveOrderState>(
      bloc: cubit,
      buildWhen: (prev, curr) =>
          prev.showsBadge != curr.showsBadge ||
          prev.status != curr.status ||
          prev.unseenUpdates != curr.unseenUpdates ||
          prev.order?.id != curr.order?.id ||
          prev.order?.barName != curr.order?.barName,
      builder: (context, state) {
        final order = state.order;
        final status = state.status;
        return AnimatedSwitcher(
          duration: orderBadgeMotion(context, 350),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SizeTransition(sizeFactor: animation, child: child),
          ),
          child: state.showsBadge && order != null && status != null
              ? ActiveOrderBadge(
                  key: ValueKey(order.id),
                  order: order,
                  status: status,
                  updates: state.unseenUpdates,
                  onTap: () {
                    cubit.markSeen(order.id);
                    AppRoute.pushOrder(context, order.id);
                  },
                )
              : const SizedBox.shrink(),
        );
      },
    );
  }
}
