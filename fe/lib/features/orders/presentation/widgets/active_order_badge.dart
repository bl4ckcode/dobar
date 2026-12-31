import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/order_status_l10n.dart';
import 'package:barz/features/orders/presentation/widgets/tracking_surfaces.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

Duration orderBadgeMotion(BuildContext context, int milliseconds) =>
    trackingMotionEnabled(context)
    ? Duration(milliseconds: milliseconds)
    : Duration.zero;

class ActiveOrderBadge extends StatelessWidget {
  final OrderModel order;
  final OrderStatus status;
  final int updates;
  final VoidCallback onTap;

  const ActiveOrderBadge({
    super.key,
    required this.order,
    required this.status,
    required this.updates,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final delivered = status == OrderStatus.completed;
    final ready = status == OrderStatus.ready;
    final accent = switch (status) {
      OrderStatus.ready => pixGreen,
      OrderStatus.completed => pixGreenDark,
      OrderStatus.cancelled => Theme.of(context).colorScheme.error,
      _ => barzGold,
    };
    final foreground = delivered ? textOnDark : colors.labelPrimary;
    final secondary = delivered ? textOnDark : colors.labelSecondary;
    final barName = order.barName ?? '';
    final title = [
      l10n.order_number(order.id),
      if (barName.isNotEmpty) barName,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BarzSpacing.md,
        BarzSpacing.xs,
        BarzSpacing.md,
        BarzSpacing.sm,
      ),
      child: Semantics(
        button: true,
        liveRegion: true,
        label: [
          title,
          orderStatusNotificationText(l10n, status),
          if (updates > 0) l10n.home_notifications('$updates'),
        ].join('. '),
        onTap: onTap,
        excludeSemantics: true,
        child: AnimatedContainer(
          key: const ValueKey('active_order_banner'),
          duration: orderBadgeMotion(context, 500),
          curve: Curves.easeInOutCubic,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: delivered ? accent : colors.surface,
            borderRadius: BorderRadius.circular(delivered ? BarzRadii.lg : 28),
            border: Border.all(color: accent.withValues(alpha: 0.5)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
                child: Row(
                  children: [
                    _StatusIcon(status: status, accent: accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: orderBadgeMotion(context, 300),
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...previous, ?current],
                        ),
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(0, 0.3),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: Column(
                          key: ValueKey(status),
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              orderStatusLabel(l10n, status),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: foreground,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              ready ? l10n.order_ready_description : title,
                              maxLines: ready ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: secondary, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    _UpdatesBalloon(count: updates, color: secondary),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  final OrderStatus status;
  final Color accent;

  const _StatusIcon({required this.status, required this.accent});

  @override
  Widget build(BuildContext context) {
    final delivered = status == OrderStatus.completed;
    return AnimatedContainer(
      duration: orderBadgeMotion(context, 500),
      curve: Curves.easeInOutCubic,
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: delivered ? textOnDark : accent.withValues(alpha: 0.15),
        shape: BoxShape.circle,
      ),
      child: AnimatedSwitcher(
        duration: orderBadgeMotion(context, 300),
        transitionBuilder: (child, animation) => ScaleTransition(
          scale: animation,
          child: FadeTransition(opacity: animation, child: child),
        ),
        child: delivered
            ? TweenAnimationBuilder<double>(
                key: const ValueKey('active_order_delivered'),
                tween: Tween(begin: 0, end: 1),
                duration: orderBadgeMotion(context, 900),
                curve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
                builder: (_, progress, _) => CustomPaint(
                  size: const Size.square(36),
                  painter: _CheckPainter(progress, accent),
                ),
              )
            : Icon(
                switch (status) {
                  OrderStatus.ready => LucideIcons.package_check,
                  OrderStatus.cancelled => LucideIcons.x,
                  _ => LucideIcons.glass_water,
                },
                key: ValueKey(status),
                size: 18,
                color: accent,
              ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  final double progress;
  final Color color;

  const _CheckPainter(this.progress, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width * 0.3, size.height * 0.52)
      ..lineTo(size.width * 0.45, size.height * 0.67)
      ..lineTo(size.width * 0.72, size.height * 0.36);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * progress),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

class _UpdatesBalloon extends StatelessWidget {
  final int count;
  final Color color;

  const _UpdatesBalloon({required this.count, required this.color});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Badge(
      isLabelVisible: count > 0,
      backgroundColor: scheme.error,
      textColor: scheme.onError,
      label: AnimatedSwitcher(
        duration: orderBadgeMotion(context, 300),
        switchInCurve: Curves.easeOutBack,
        transitionBuilder: (child, animation) =>
            ScaleTransition(scale: animation, child: child),
        child: Text(count > 9 ? '9+' : '$count', key: ValueKey(count)),
      ),
      child: Icon(LucideIcons.message_circle, size: 22, color: color),
    );
  }
}
