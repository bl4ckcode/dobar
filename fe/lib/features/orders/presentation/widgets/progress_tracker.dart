import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/orders/presentation/widgets/tracking_surfaces.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class StageStep {
  final OrderStatus status;
  final IconData icon;
  final String Function(AppLocalizations l10n) label;
  final String Function(AppLocalizations l10n) sub;

  const StageStep({
    required this.status,
    required this.icon,
    required this.label,
    required this.sub,
  });
}

final List<StageStep> _stages = [
  StageStep(
    status: OrderStatus.confirmed,
    icon: LucideIcons.clipboard_check,
    label: (l10n) => l10n.order_stage_ordered,
    sub: (l10n) => l10n.order_stage_ordered_sub,
  ),
  StageStep(
    status: OrderStatus.preparing,
    icon: LucideIcons.glass_water,
    label: (l10n) => l10n.order_stage_preparing,
    sub: (l10n) => l10n.order_stage_preparing_sub,
  ),
  StageStep(
    status: OrderStatus.ready,
    icon: LucideIcons.package_check,
    label: (l10n) => l10n.order_stage_ready,
    sub: (l10n) => l10n.order_stage_ready_sub,
  ),
  StageStep(
    status: OrderStatus.completed,
    icon: LucideIcons.sparkles,
    label: (l10n) => l10n.order_stage_served,
    sub: (l10n) => l10n.order_stage_served_sub,
  ),
];

/// Index of the tracker stage for [status]; -1 when the order was cancelled.
int stageIndexFor(OrderStatus status) {
  switch (status) {
    case OrderStatus.pending:
    case OrderStatus.confirmed:
      return 0;
    case OrderStatus.preparing:
      return 1;
    case OrderStatus.ready:
      return 2;
    case OrderStatus.completed:
      return 3;
    case OrderStatus.cancelled:
      return -1;
  }
}

/// Viewport width from which the tracker lays its stages out in a row.
const double kTrackerHorizontalBreakpoint = 768;

/// Ordered → Preparing → Ready → Served, horizontal on wide screens and a
/// vertical timeline on phones.
class DobarProgressTracker extends StatelessWidget {
  final OrderStatus currentStatus;

  const DobarProgressTracker({super.key, required this.currentStatus});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = TrackingStyle.of(context);
    final index = stageIndexFor(currentStatus);
    final isReady =
        currentStatus == OrderStatus.ready ||
        currentStatus == OrderStatus.completed;
    final wide =
        MediaQuery.sizeOf(context).width >= kTrackerHorizontalBreakpoint;

    String sub(int i) {
      // Not confirmed yet: say so instead of the stage's "Confirmed".
      if (i == 0 && currentStatus == OrderStatus.pending) {
        return l10n.order_status_pending;
      }
      return _stages[i].sub(l10n);
    }

    final stages = [
      for (var i = 0; i < _stages.length; i++)
        _StageView(
          step: _stages[i],
          label: _stages[i].label(l10n),
          sub: sub(i),
          completed: i < index,
          active: i == index,
          isReady: isReady,
          style: style,
        ),
    ];

    return wide
        ? _Horizontal(stages: stages, index: index, style: style, l10n: l10n)
        : _Vertical(stages: stages, index: index, style: style, l10n: l10n);
  }
}

class _StageView {
  final StageStep step;
  final String label;
  final String sub;
  final bool completed;
  final bool active;
  final bool isReady;
  final TrackingStyle style;

  const _StageView({
    required this.step,
    required this.label,
    required this.sub,
    required this.completed,
    required this.active,
    required this.isReady,
    required this.style,
  });

  Color get accent => isReady ? style.success : barzGold;

  Color get labelColor => active || completed
      ? style.foreground
      : style.mutedForeground.withValues(alpha: 0.6);
}

class _StageDot extends StatelessWidget {
  final _StageView stage;
  final double holder;
  final double idleOpacity;

  const _StageDot({
    required this.stage,
    required this.holder,
    required this.idleOpacity,
  });

  @override
  Widget build(BuildContext context) {
    final style = stage.style;
    final idle = !stage.completed && !stage.active;
    final BoxDecoration decoration;
    if (stage.completed) {
      decoration = BoxDecoration(
        shape: BoxShape.circle,
        gradient: TrackingStyle.goldGradient,
        boxShadow: TrackingStyle.glow(barzGold),
      );
    } else if (stage.active) {
      decoration = stage.isReady
          ? BoxDecoration(
              shape: BoxShape.circle,
              color: style.success,
              boxShadow: TrackingStyle.glow(style.success, strength: 0.55),
            )
          : BoxDecoration(
              shape: BoxShape.circle,
              gradient: TrackingStyle.goldGradient,
              boxShadow: [
                BoxShadow(
                  color: barzGold.withValues(alpha: 0.55),
                  blurRadius: 60,
                ),
              ],
            );
    } else {
      decoration = BoxDecoration(
        shape: BoxShape.circle,
        color: style.muted,
        border: Border.all(color: style.border),
      );
    }

    return SizedBox(
      width: holder,
      height: holder,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (stage.active) PulseRing(color: stage.accent, size: holder + 16),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 500),
            opacity: idle ? idleOpacity : 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              width: 48,
              height: 48,
              decoration: decoration,
              child: Icon(
                stage.completed ? LucideIcons.check : stage.step.icon,
                size: 20,
                color: idle ? style.mutedForeground : barzDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Horizontal extends StatelessWidget {
  final List<_StageView> stages;
  final int index;
  final TrackingStyle style;
  final AppLocalizations l10n;

  const _Horizontal({
    required this.stages,
    required this.index,
    required this.style,
    required this.l10n,
  });

  static const _ease = Cubic(0.22, 1, 0.36, 1);

  @override
  Widget build(BuildContext context) {
    final fraction = index <= 0 ? 0.0 : index / (stages.length - 1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Stack(
          children: [
            Positioned(
              left: width * 0.1,
              right: width * 0.1,
              top: 44,
              height: 4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: style.muted,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Positioned(
              left: width * 0.1,
              top: 44,
              height: 4,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: fraction),
                duration: trackingMotionEnabled(context)
                    ? const Duration(milliseconds: 1200)
                    : Duration.zero,
                curve: _ease,
                builder: (context, value, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: SizedBox(
                    width: value * width * 0.8,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: TrackingStyle.lineGradient,
                      ),
                      child: ShimmerSweep(),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < stages.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _column(stages[i]).entrance(
                        context,
                        delay: Duration(milliseconds: 100 * i),
                        dy: 10,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _column(_StageView stage) {
    return Column(
      children: [
        _StageDot(stage: stage, holder: 56, idleOpacity: 0.4),
        const SizedBox(height: 12),
        Text(
          stage.label,
          textAlign: TextAlign.center,
          style: TrackingStyle.display(fontSize: 14, color: stage.labelColor),
        ),
        const SizedBox(height: 2),
        Text(
          (stage.active ? l10n.order_stage_now : stage.sub).toUpperCase(),
          textAlign: TextAlign.center,
          style: style.caption(
            fontSize: 11,
            tracking: 0.15,
            color: stage.active
                ? barzGold
                : style.mutedForeground.withValues(alpha: 0.5),
          ),
        ),
      ],
    );
  }
}

class _Vertical extends StatelessWidget {
  final List<_StageView> stages;
  final int index;
  final TrackingStyle style;
  final AppLocalizations l10n;

  const _Vertical({
    required this.stages,
    required this.index,
    required this.style,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Column(
        children: [
          for (var i = 0; i < stages.length; i++)
            _row(context, stages[i], i).entrance(
              context,
              delay: Duration(milliseconds: 80 * i),
              dy: 0,
              dx: -10,
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, _StageView stage, int i) {
    final isLast = i == stages.length - 1;
    return Stack(
      children: [
        if (!isLast)
          Positioned(
            left: 23,
            top: 48,
            bottom: 0,
            width: 2,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(1),
              child: ColoredBox(
                color: style.muted,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: i < index ? 1.0 : 0.0),
                    duration: trackingMotionEnabled(context)
                        ? const Duration(milliseconds: 800)
                        : Duration.zero,
                    curve: Curves.easeOut,
                    builder: (context, value, _) => FractionallySizedBox(
                      heightFactor: value,
                      widthFactor: 1,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [barzGold, barzGoldLight],
                          ),
                        ),
                        child: ShimmerSweep(axis: Axis.vertical),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(bottom: isLast ? 0 : 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _StageDot(stage: stage, holder: 48, idleOpacity: 0.5),
              const SizedBox(width: 16),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              stage.label,
                              style: TrackingStyle.display(
                                color: stage.labelColor,
                              ),
                            ),
                          ),
                          if (stage.active) _NowPill(stage: stage, l10n: l10n),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        stage.sub,
                        style: TextStyle(
                          fontSize: 12,
                          color: stage.active
                              ? style.mutedForeground
                              : style.mutedForeground.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NowPill extends StatelessWidget {
  final _StageView stage;
  final AppLocalizations l10n;

  const _NowPill({required this.stage, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final color = stage.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        l10n.order_stage_now.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.8,
          color: stage.isReady ? color : barzGold,
        ),
      ),
    );
  }
}
