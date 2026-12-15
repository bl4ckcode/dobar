import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/core/design/tokens/dobar_colors.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/order_status_l10n.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

/// Floating shortcut back to the customer's in-progress order.
class ActiveOrderBanner extends StatelessWidget {
  final ActiveOrderCubit cubit;

  const ActiveOrderBanner({super.key, required this.cubit});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ActiveOrderCubit, ActiveOrderState>(
      bloc: cubit,
      buildWhen: (prev, curr) =>
          prev.hasActiveOrder != curr.hasActiveOrder ||
          prev.status != curr.status ||
          prev.order?.id != curr.order?.id ||
          prev.order?.barName != curr.order?.barName,
      builder: (context, state) {
        final order = state.order;
        final status = state.status;
        if (!state.hasActiveOrder || order == null || status == null) {
          return const SizedBox.shrink();
        }
        final l10n = AppLocalizations.of(context)!;
        final colors = context.dobarColors;
        final isReady = status == OrderStatus.ready;
        final accent = isReady ? pixGreen : barzGold;
        final title = [
          l10n.order_number(order.id),
          if (order.barName != null && order.barName!.isNotEmpty)
            order.barName!,
        ].join(' · ');

        return Semantics(
          button: true,
          label: '$title. ${orderStatusLabel(l10n, status)}',
          excludeSemantics: true,
          child: Material(
            key: const ValueKey('active_order_banner'),
            color: colors.surface,
            elevation: 6,
            shadowColor: Colors.black26,
            borderRadius: BorderRadius.circular(28),
            child: InkWell(
              borderRadius: BorderRadius.circular(28),
              onTap: () => AppRoute.pushOrder(context, order.id),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: accent.withValues(alpha: 0.5)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isReady
                            ? LucideIcons.package_check
                            : LucideIcons.glass_water,
                        size: 18,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            orderStatusLabel(l10n, status),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.labelPrimary,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.labelSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      LucideIcons.chevron_right,
                      size: 18,
                      color: colors.labelSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ).animate().fadeIn(duration: 250.ms).slideY(begin: 0.3, end: 0);
      },
    );
  }
}
