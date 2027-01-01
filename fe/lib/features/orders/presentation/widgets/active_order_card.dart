import 'dart:async';

import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/utils/money.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/orders/presentation/order_status_l10n.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:barz/features/orders/presentation/widgets/order_status_style.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class ActiveOrderCard extends StatelessWidget {
  const ActiveOrderCard({super.key, required this.entry, required this.onTap});

  final TrackedOrder entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final order = entry.order;
    final status = entry.status;
    final accent = orderStatusAccent(context, status);
    final rest = context.dobarColors.buttonPrimary.withValues(alpha: 0.34);
    final compact = context.hubCompact;
    final largeText = context.hubLargeText;
    final summary = Text(
      orderItemsSummary(order),
      maxLines: largeText ? null : 1,
      overflow: largeText ? null : TextOverflow.ellipsis,
      style: context.hubMuted(11),
    );
    final total = Text(
      formatBrl(order.totalPrice),
      style: context.hubText(15, weight: FontWeight.w700),
    );
    final track = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            l10n.order_track_action,
            style: context.hubText(10, weight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 3),
        Icon(
          LucideIcons.chevron_right,
          size: 15,
          color: context.dobarColors.labelPrimary,
        ),
      ],
    );
    return TweenAnimationBuilder<Color?>(
      key: ValueKey((order.id, status == OrderStatus.ready)),
      tween: ColorTween(
        begin: status == OrderStatus.ready ? pixGreen : rest,
        end: rest,
      ),
      duration: orderBadgeMotion(context, 500),
      builder: (context, border, child) => HubCard(
        radius: 20,
        padding: EdgeInsets.all(compact ? 18 : 22),
        borderColor: border,
        onTap: onTap,
        child: child!,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  orderTitle(l10n, order),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.hubText(12, weight: FontWeight.w600),
                ),
              ),
              Icon(
                LucideIcons.arrow_up_right,
                size: 20,
                color: context.hubAccent,
              ),
            ],
          ),
          const SizedBox(height: 5),
          _OrderMeta(number: order.id, createdAt: order.createdAt),
          const SizedBox(height: 24),
          Semantics(
            liveRegion: true,
            child: AnimatedSwitcher(
              duration: orderBadgeMotion(context, 400),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              child: _StatusHeadline(
                key: ValueKey(status),
                status: status,
                accent: accent,
              ),
            ),
          ),
          if (status != OrderStatus.cancelled) ...[
            const SizedBox(height: 23),
            _OrderProgress(status: status),
          ],
          const SizedBox(height: 23),
          Divider(height: 1, color: context.hubBorder),
          const SizedBox(height: 15),
          if (largeText) ...[
            summary,
            const SizedBox(height: 12),
            total,
          ] else
            Row(
              children: [
                Expanded(child: summary),
                const SizedBox(width: 12),
                total,
              ],
            ),
          const SizedBox(height: 18),
          if (compact || largeText) ...[
            _ConnectionHint(entry: entry),
            const SizedBox(height: 10),
            track,
          ] else
            Row(
              children: [
                Expanded(child: _ConnectionHint(entry: entry)),
                const SizedBox(width: 10),
                track,
              ],
            ),
        ],
      ),
    );
  }
}

class _OrderMeta extends StatefulWidget {
  const _OrderMeta({required this.number, required this.createdAt});

  final int number;
  final DateTime createdAt;

  @override
  State<_OrderMeta> createState() => _OrderMetaState();
}

class _OrderMetaState extends State<_OrderMeta> {
  late final Timer _clock = Timer.periodic(
    const Duration(seconds: 30),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _clock;
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final elapsed = DateTime.now().difference(widget.createdAt);
    final ago = elapsed.inMinutes < 1
        ? l10n.order_just_now
        : elapsed.inHours < 1
        ? l10n.order_minutes_ago(elapsed.inMinutes)
        : l10n.order_hours_ago(elapsed.inHours);
    return Text(
      '${l10n.order_number(widget.number)}  ·  $ago',
      style: context.hubMuted(11),
    );
  }
}

class _StatusHeadline extends StatelessWidget {
  const _StatusHeadline({
    super.key,
    required this.status,
    required this.accent,
  });

  final OrderStatus status;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final emphasized =
        status == OrderStatus.ready ||
        status == OrderStatus.completed ||
        status == OrderStatus.cancelled;
    final tint = orderStatusTint(context, status);
    final icon = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: tint.withValues(alpha: 0.28)),
      ),
      child: Icon(orderStatusIcon(status), size: 25, color: accent),
    );
    final label = Text(
      orderStatusLabel(l10n, status),
      style: context
          .hubHeading(context.hubCompact ? 24 : 27, spacing: -0.8)
          .copyWith(color: emphasized ? accent : null),
    );
    final stacked = context.hubLargeText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (stacked) ...[
          icon,
          const SizedBox(height: BarzSpacing.sm),
          label,
        ] else
          Row(
            children: [
              icon,
              const SizedBox(width: BarzSpacing.md),
              Expanded(child: label),
            ],
          ),
        const SizedBox(height: 10),
        Text(orderStatusDescription(l10n, status), style: context.hubMuted(12)),
      ],
    );
  }
}

class _OrderProgress extends StatelessWidget {
  const _OrderProgress({required this.status});

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final step = orderStatusStep(status);
    final showLabels = !context.hubLargeText;
    final labels = [
      l10n.order_stage_ordered,
      l10n.order_stage_preparing,
      l10n.order_status_ready,
      l10n.order_stage_served,
    ];
    return Semantics(
      container: true,
      label: l10n.order_progress_step(
        step,
        labels.length,
        orderStatusLabel(l10n, status),
      ),
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, label) in labels.indexed) ...[
            if (index > 0) const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ProgressSegment(
                    status: status,
                    filled: index < step,
                    current: index == step - 1,
                  ),
                  if (showLabels) ...[
                    const SizedBox(height: BarzSpacing.sm),
                    Text(
                      label,
                      style: index == step - 1
                          ? context.hubText(9)
                          : context.hubMuted(9),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProgressSegment extends StatelessWidget {
  const _ProgressSegment({
    required this.status,
    required this.filled,
    required this.current,
  });

  final OrderStatus status;
  final bool filled;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final color = !filled
        ? context.hubFill
        : current && status == OrderStatus.ready
        ? pixGreen
        : current && status == OrderStatus.completed
        ? pixGreenDark
        : context.dobarColors.buttonPrimary;
    final bar = AnimatedContainer(
      duration: orderBadgeMotion(context, 400),
      height: 4,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(BarzRadii.full),
      ),
    );
    if (!current) return bar;
    return TweenAnimationBuilder<double>(
      key: ValueKey(status),
      tween: Tween(begin: 0, end: 1),
      duration: orderBadgeMotion(context, 800),
      curve: Curves.easeInOut,
      builder: (context, t, child) =>
          Opacity(opacity: 0.5 + (t - 0.5).abs(), child: child),
      child: bar,
    );
  }
}

class _ConnectionHint extends StatelessWidget {
  const _ConnectionHint({required this.entry});

  final TrackedOrder entry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Wrap(
      spacing: 5,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (entry.status.isActive)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: pixGreen,
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 5),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  entry.isLive ? l10n.order_live : l10n.order_auto_refresh,
                  style: context.hubMuted(9),
                ),
              ),
            ],
          ),
        if (entry.unseenUpdates > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: context.hubFill,
              borderRadius: BorderRadius.circular(BarzRadii.full),
            ),
            child: Text(
              l10n.order_unseen_updates(entry.unseenUpdates),
              style: context.hubMuted(9).copyWith(fontWeight: FontWeight.w500),
            ),
          ),
      ],
    );
  }
}

class ActiveOrderStrip extends StatelessWidget {
  const ActiveOrderStrip({super.key, required this.entry, required this.onTap});

  final TrackedOrder entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Semantics(
      button: true,
      liveRegion: true,
      child: HubCard(
        radius: BarzRadii.lg,
        padding: const EdgeInsets.all(14),
        onTap: onTap,
        child: Row(
          children: [
            Icon(
              orderStatusIcon(entry.status),
              size: 18,
              color: orderStatusAccent(context, entry.status),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                '${l10n.order_number(entry.order.id)} · '
                '${orderStatusLabel(l10n, entry.status)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.hubText(12),
              ),
            ),
            Icon(
              LucideIcons.chevron_right,
              size: 18,
              color: context.dobarColors.labelSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
