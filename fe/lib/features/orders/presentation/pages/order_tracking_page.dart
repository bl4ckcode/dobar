import 'dart:async';
import 'dart:math' as math;

import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/core/services/email_prompt_service.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/theme/theme_cubit.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/bloc/order_bloc.dart';
import 'package:barz/features/orders/presentation/bloc/order_event.dart';
import 'package:barz/features/orders/presentation/bloc/order_state.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/order_status_l10n.dart';
import 'package:barz/features/orders/presentation/widgets/order_summary_card.dart';
import 'package:barz/features/orders/presentation/widgets/progress_tracker.dart';
import 'package:barz/features/orders/presentation/widgets/tracking_surfaces.dart';
import 'package:barz/features/orders/presentation/widgets/venue_table_info.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/user/domain/usecases/user_usecase.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:barz/shared/presentation/widget/email_prompt_modal.dart';
import 'package:confetti/confetti.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:go_router/go_router.dart';

/// Customer view of one order's progress.
///
/// Expects an [OrderBloc] (with `LoadOrderTimeline` dispatched) from the
/// route. Live status comes from the app-wide [ActiveOrderCubit] (WebSocket,
/// with polling while disconnected); the global ActiveOrderHost shows the
/// status-change notifications, so this page only updates its own visuals.
class OrderTrackingPage extends StatefulWidget {
  final int orderId;

  /// Injectable for tests; defaults to the app-wide instance.
  final ActiveOrderCubit? activeOrderCubit;

  const OrderTrackingPage({
    super.key,
    required this.orderId,
    this.activeOrderCubit,
  });

  @override
  State<OrderTrackingPage> createState() => _OrderTrackingPageState();
}

class _OrderTrackingPageState extends State<OrderTrackingPage> {
  late final ActiveOrderCubit _activeOrders;
  late final _GoldConfetti _confetti;
  final ValueNotifier<Duration> _elapsed = ValueNotifier(Duration.zero);
  Timer? _elapsedTimer;

  OrderModel? _order;
  OrderStatus? _currentStatus;
  bool _hasShownEmailPrompt = false;

  @override
  void initState() {
    super.initState();
    _activeOrders =
        widget.activeOrderCubit ?? getItInjector<ActiveOrderCubit>();
    _confetti = _GoldConfetti();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs again when a route covering this page is removed.
    _markSeenIfVisible();
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _elapsed.dispose();
    _confetti.dispose();
    super.dispose();
  }

  void _onOrderLoaded(OrderModel order) {
    _order = order;
    final status = OrderStatus.fromString(order.status);
    _applyStatus(status);
    if (status.isActive) {
      // Make this the app-wide live order (WebSocket + shortcut).
      _activeOrders.trackOrder(order);
    }
    _markSeenIfVisible();
    _updateElapsed();
    setState(() {}); // items, payment and totals may have changed
  }

  void _onLiveStatus(ActiveOrderState state) {
    final status = state.status;
    if (state.order?.id != widget.orderId || status == null) return;
    _markSeenIfVisible();
    if (status == _currentStatus) return;
    _applyStatus(status);
    // Refresh items, payment and history for the new status.
    context.read<OrderBloc>().add(LoadOrderTimeline(orderId: widget.orderId));
  }

  /// Acknowledges updates only once the customer can actually see the order.
  void _markSeenIfVisible() {
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    if (visible && _order != null) _activeOrders.markSeen(widget.orderId);
  }

  void _applyStatus(OrderStatus status) {
    final previous = _currentStatus;
    if (previous == status) return;
    // Ignore stale reads (statuses only move forward).
    if (previous != null &&
        (previous.isTerminal || status.rank < previous.rank)) {
      return;
    }
    setState(() => _currentStatus = status);
    if (previous == null) return; // first load: no celebration
    if (status == OrderStatus.ready) {
      _confetti.fire(motion: trackingMotionEnabled(context));
    }
    if (status == OrderStatus.completed) _maybeShowEmailPrompt();
  }

  /// Time since the order was placed; frozen once the order is finished.
  void _updateElapsed() {
    final order = _order;
    if (order == null) return;
    final finished = _currentStatus?.isTerminal ?? false;
    _elapsedTimer?.cancel();
    void tick() {
      final end = finished ? order.updatedAt : DateTime.now();
      final value = end.difference(order.createdAt);
      _elapsed.value = value.isNegative ? Duration.zero : value;
    }

    tick();
    if (!finished) {
      _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    }
  }

  void _goBack() {
    // Checkout replaces the stack (context.go), so there may be nothing to pop.
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoute.home.path);
    }
  }

  void _goHome() => context.go(AppRoute.home.path);

  void _reload() {
    context.read<OrderBloc>().add(LoadOrderTimeline(orderId: widget.orderId));
  }

  void _toast(String title, {String? description, IconData? icon}) {
    final style = TrackingStyle.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: style.isDark
              ? const Color(0xFF141414)
              : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: style.glassBorder),
          ),
          content: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: barzGold),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: style.foreground,
                      ),
                    ),
                    if (description != null)
                      Text(
                        description,
                        style: TextStyle(
                          fontSize: 12,
                          color: style.mutedForeground,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = TrackingStyle.of(context);
    final status = _currentStatus;

    return MultiBlocListener(
      listeners: [
        BlocListener<OrderBloc, OrderState>(
          listener: (context, state) {
            if (state is OrderTimelineLoaded &&
                state.order.id == widget.orderId) {
              _onOrderLoaded(state.order);
            }
          },
        ),
        BlocListener<ActiveOrderCubit, ActiveOrderState>(
          bloc: _activeOrders,
          listener: (context, state) => _onLiveStatus(state),
        ),
      ],
      child: Scaffold(
        backgroundColor: style.isDark ? barzDark : Colors.white,
        body: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topCenter,
              radius: 1.5,
              colors: style.isDark
                  ? const [Color(0xFF141414), barzDark]
                  : const [Color(0xFFFAFAFA), Colors.white],
            ),
          ),
          child: Stack(
            children: [
              _AmbientGlow(isDark: style.isDark),
              SafeArea(
                bottom: false,
                child: BlocBuilder<OrderBloc, OrderState>(
                  buildWhen: (prev, curr) =>
                      curr is! OrderLoading || _order == null,
                  builder: (context, state) {
                    if (_order == null && state is OrderError) {
                      return _ErrorView(
                        onRetry: _reload,
                        onBack: _goBack,
                        style: style,
                        l10n: l10n,
                      );
                    }
                    if (_order == null || status == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return _buildContent(context, l10n, style, status);
                  },
                ),
              ),
              ..._confetti.widgets(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    AppLocalizations l10n,
    TrackingStyle style,
    OrderStatus status,
  ) {
    final order = _order!;
    final wide =
        MediaQuery.sizeOf(context).width >= kTrackerHorizontalBreakpoint;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 64),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 768),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TopBar(
                  elapsed: _elapsed,
                  style: style,
                  l10n: l10n,
                  onBack: _goBack,
                  live: _LiveDot(
                    cubit: _activeOrders,
                    orderId: widget.orderId,
                    status: status,
                    l10n: l10n,
                  ),
                ),
                _Hero(
                  orderId: widget.orderId,
                  barName: order.barName,
                  status: status,
                  style: style,
                  l10n: l10n,
                  wide: wide,
                ).entrance(context, dy: 12),
                GlassPanel(
                  elevated: true,
                  padding: EdgeInsets.all(wide ? 28 : 20),
                  child: status == OrderStatus.cancelled
                      ? _CancelledNotice(l10n: l10n)
                      : DobarProgressTracker(currentStatus: status),
                ).entrance(context, delay: const Duration(milliseconds: 150)),
                const SizedBox(height: 24),
                OrderSummaryCard(
                  order: order,
                ).entrance(context, delay: const Duration(milliseconds: 250)),
                const SizedBox(height: 24),
                if (status != OrderStatus.cancelled) ...[
                  VenueTableInfo(
                    tableNumber:
                        context.watch<CheckinBloc>().state.tableNumber ?? '—',
                    onCallWaiter: () => _toast(
                      l10n.support_on_the_way,
                      icon: LucideIcons.bell_ring,
                    ),
                    onDirections: () => _toast(
                      l10n.directions_opening,
                      icon: LucideIcons.map_pin,
                    ),
                  ).entrance(context, delay: const Duration(milliseconds: 350)),
                  const SizedBox(height: 32),
                ],
                _Footer(
                  style: style,
                  l10n: l10n,
                  onHome: _goHome,
                  onHelp: () => _toast(
                    l10n.support_on_the_way,
                    description: l10n.order_support_description,
                  ),
                ).entrance(
                  context,
                  delay: const Duration(milliseconds: 450),
                  dy: 0,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _maybeShowEmailPrompt() async {
    if (_hasShownEmailPrompt) return;

    final sessionState = context.read<SessionBloc>().state;
    final user = sessionState.currentSession?.user;
    if (user == null) return;

    final emailPromptService = getItInjector<EmailPromptService>();
    final hasEmail = user.email != null && user.email!.isNotEmpty;

    if (!emailPromptService.shouldShowPrompt(hasEmail: hasEmail)) return;

    _hasShownEmailPrompt = true;

    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;

    final userUsecase = getItInjector<UserUsecase>();

    await EmailPromptModal.show(
      context,
      onSubmit: (email) async {
        final result = await userUsecase.updateProfile(email: email);
        result.fold(
          (failure) => throw Exception(failure.errorMessage),
          (_) async => await emailPromptService.clearDismissed(),
        );
      },
      onDismiss: () async {
        await emailPromptService.markDismissed();
      },
    );
  }
}

/// Gold haze over the top of the screen: an ellipse 600×300 centred just
/// above the viewport.
class _AmbientGlow extends StatelessWidget {
  final bool isDark;

  const _AmbientGlow({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: 420,
      child: IgnorePointer(
        child: Opacity(
          opacity: isDark ? 0.6 : 0.4,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minWidth: 600,
              maxWidth: 600,
              minHeight: 600,
              maxHeight: 600,
              child: Transform.translate(
                offset: const Offset(0, -342), // centre at 10% above the top
                child: Transform.scale(
                  scaleX: 2,
                  child: Container(
                    width: 600,
                    height: 600,
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        radius: 0.5,
                        colors: [
                          barzGold.withValues(alpha: 0.25),
                          barzGold.withValues(alpha: 0),
                        ],
                        stops: const [0, 0.7],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final ValueListenable<Duration> elapsed;
  final TrackingStyle style;
  final AppLocalizations l10n;
  final VoidCallback onBack;
  final Widget live;

  const _TopBar({
    required this.elapsed,
    required this.style,
    required this.l10n,
    required this.onBack,
    required this.live,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 16),
      child: Row(
        children: [
          _GlassIconButton(
            icon: LucideIcons.arrow_left,
            label: l10n.back,
            onTap: onBack,
            style: style,
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(LucideIcons.clock, size: 14, color: barzGold),
                const SizedBox(width: 8),
                ValueListenableBuilder<Duration>(
                  valueListenable: elapsed,
                  builder: (context, value, _) {
                    final hours = value.inHours;
                    final mm = (value.inMinutes % 60).toString().padLeft(
                      2,
                      '0',
                    );
                    final ss = (value.inSeconds % 60).toString().padLeft(
                      2,
                      '0',
                    );
                    return Text(
                      hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss',
                      style: TrackingStyle.display(
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        color: style.mutedForeground,
                      ).copyWith(letterSpacing: 3),
                    );
                  },
                ),
                live,
              ],
            ),
          ),
          _GlassIconButton(
            icon: style.isDark ? LucideIcons.sun : LucideIcons.moon,
            iconColor: style.isDark ? barzGold : style.foreground,
            label: l10n.order_toggle_theme,
            onTap: () => getItInjector<ThemeCubit>().toggleTheme(),
            style: style,
          ),
        ],
      ),
    );
  }
}

/// Small amber ping next to the timer while live updates are down (the
/// status is then polled). Nothing is shown while the socket is healthy.
class _LiveDot extends StatelessWidget {
  final ActiveOrderCubit cubit;
  final int orderId;
  final OrderStatus status;
  final AppLocalizations l10n;

  const _LiveDot({
    required this.cubit,
    required this.orderId,
    required this.status,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ActiveOrderCubit, ActiveOrderState>(
      bloc: cubit,
      buildWhen: (prev, curr) =>
          prev.isLive != curr.isLive || prev.order?.id != curr.order?.id,
      builder: (context, state) {
        final tracked = state.order?.id == orderId;
        if (status.isTerminal || !tracked || state.isLive) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Tooltip(
            message: l10n.order_reconnecting,
            child: Semantics(
              label: l10n.order_reconnecting,
              child: const PingDot(color: warningOrange, size: 6),
            ),
          ),
        );
      },
    );
  }
}

class _Hero extends StatelessWidget {
  final int orderId;
  final String? barName;
  final OrderStatus status;
  final TrackingStyle style;
  final AppLocalizations l10n;
  final bool wide;

  const _Hero({
    required this.orderId,
    required this.barName,
    required this.status,
    required this.style,
    required this.l10n,
    required this.wide,
  });

  @override
  Widget build(BuildContext context) {
    final name = (barName ?? '').trim();
    final split = name.lastIndexOf(' ');
    final lead = split > 0 ? '${name.substring(0, split)} ' : '';
    final last = split > 0 ? name.substring(split + 1) : name;
    final titleStyle = TrackingStyle.display(
      fontSize: wide ? 48 : 36,
      fontWeight: FontWeight.bold,
      color: style.foreground,
      height: 1.1,
    );

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 32),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.glass_water, size: 14, color: barzGold),
              const SizedBox(width: 8),
              Text(
                l10n.order_number(orderId).toUpperCase(),
                style: style.caption(tracking: 0.3),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (name.isNotEmpty)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: lead),
                  TextSpan(
                    text: last,
                    style: const TextStyle(color: barzGold),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
              style: titleStyle,
            ),
          const SizedBox(height: 20),
          AnimatedSwitcher(
            duration: trackingMotionEnabled(context)
                ? const Duration(milliseconds: 300)
                : Duration.zero,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween(begin: 0.9, end: 1.0).animate(animation),
                child: child,
              ),
            ),
            child: _StatusPill(
              key: ValueKey('status_pill_${status.name}'),
              status: status,
              style: style,
              l10n: l10n,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final OrderStatus status;
  final TrackingStyle style;
  final AppLocalizations l10n;

  const _StatusPill({
    super.key,
    required this.status,
    required this.style,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      OrderStatus.pending => (l10n.order_status_pending, barzGold),
      OrderStatus.confirmed ||
      OrderStatus.preparing => (l10n.order_pill_preparing, barzGold),
      OrderStatus.ready => (l10n.order_pill_ready, style.success),
      OrderStatus.completed => (orderStatusLabel(l10n, status), style.success),
      OrderStatus.cancelled => (orderStatusLabel(l10n, status), errorRed),
    };
    return Semantics(
      liveRegion: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: style.glass,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: style.glassBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PingDot(color: color),
            const SizedBox(width: 10),
            Text(
              label.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 2.4,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final TrackingStyle style;
  final Color? iconColor;

  const _GlassIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.style,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Ink(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: style.glass,
                shape: BoxShape.circle,
                border: Border.all(color: style.glassBorder),
              ),
              child: Icon(icon, size: 16, color: iconColor ?? style.foreground),
            ),
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final TrackingStyle style;
  final AppLocalizations l10n;
  final VoidCallback onHome;
  final VoidCallback onHelp;

  const _Footer({
    required this.style,
    required this.l10n,
    required this.onHome,
    required this.onHelp,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TextButton.icon(
          onPressed: onHome,
          icon: const Icon(LucideIcons.arrow_left, size: 16),
          label: Text(l10n.order_back_home),
          style: ButtonStyle(
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) =>
                  states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.focused)
                  ? style.foreground
                  : style.mutedForeground,
            ),
          ),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: onHelp,
          icon: const Icon(LucideIcons.circle_question_mark, size: 14),
          label: Text(l10n.order_need_help),
          style: ButtonStyle(
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            textStyle: WidgetStatePropertyAll(
              Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 12),
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) =>
                  states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.focused)
                  ? barzGold
                  : style.mutedForeground.withValues(alpha: 0.7),
            ),
          ),
        ),
      ],
    );
  }
}

class _CancelledNotice extends StatelessWidget {
  final AppLocalizations l10n;

  const _CancelledNotice({required this.l10n});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: errorRed.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: const Icon(LucideIcons.circle_x, color: errorRed),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            l10n.order_cancelled_title,
            style: TrackingStyle.display(
              fontSize: 16,
              color: TrackingStyle.of(context).foreground,
            ),
          ),
        ),
      ],
    );
  }
}

class _ErrorView extends StatelessWidget {
  final VoidCallback onRetry;
  final VoidCallback onBack;
  final TrackingStyle style;
  final AppLocalizations l10n;

  const _ErrorView({
    required this.onRetry,
    required this.onBack,
    required this.style,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              LucideIcons.circle_alert,
              size: 40,
              color: style.mutedForeground,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.error_generic,
              textAlign: TextAlign.center,
              style: TrackingStyle.display(color: style.foreground),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: onRetry, child: Text(l10n.retry)),
            TextButton(onPressed: onBack, child: Text(l10n.back)),
          ],
        ),
      ),
    );
  }
}

/// Gold stars and dots from the left, right, then centre (200 ms later),
/// with a short haptic pattern. Visuals are skipped under reduced motion.
class _GoldConfetti {
  static const _colors = [
    Color(0xFFFFDE59),
    Color(0xFFFFE98A),
    Color(0xFFFFFFFF),
    Color(0xFFFFC700),
  ];

  final _left = ConfettiController(duration: const Duration(milliseconds: 60));
  final _right = ConfettiController(duration: const Duration(milliseconds: 60));
  final _center = ConfettiController(
    duration: const Duration(milliseconds: 60),
  );
  Timer? _delayed;

  void fire({required bool motion}) {
    if (motion) {
      _left.play();
      _right.play();
      _delayed?.cancel();
      _delayed = Timer(const Duration(milliseconds: 200), _center.play);
    }
    unawaited(_haptics());
  }

  Future<void> _haptics() async {
    // Mirrors navigator.vibrate([30, 40, 30, 40, 80]).
    await HapticFeedback.lightImpact();
    await Future.delayed(const Duration(milliseconds: 70));
    await HapticFeedback.lightImpact();
    await Future.delayed(const Duration(milliseconds: 70));
    await HapticFeedback.heavyImpact();
  }

  void dispose() {
    _delayed?.cancel();
    _left.dispose();
    _right.dispose();
    _center.dispose();
  }

  List<Widget> widgets() => [
    _burst(_left, const Alignment(-0.6, -0.4)),
    _burst(_right, const Alignment(0.6, -0.4)),
    _burst(_center, const Alignment(0, -0.5)),
  ];

  Widget _burst(ConfettiController controller, Alignment origin) {
    return Align(
      alignment: origin,
      child: ConfettiWidget(
        confettiController: controller,
        blastDirectionality: BlastDirectionality.explosive,
        shouldLoop: false,
        emissionFrequency: 1,
        numberOfParticles: 22,
        maxBlastForce: 28,
        minBlastForce: 10,
        gravity: 0.25,
        particleDrag: 0.06,
        minimumSize: const Size(8, 8),
        maximumSize: const Size(14, 14),
        colors: _colors,
        createParticlePath: _particle,
      ),
    );
  }

  static int _shape = 0;

  /// Alternates five-point stars and circles (40 : 25 in the prototype).
  static Path _particle(Size size) {
    _shape = (_shape + 1) % 8;
    if (_shape >= 5) {
      return Path()..addOval(Rect.fromLTWH(0, 0, size.width, size.height));
    }
    final path = Path();
    final outer = size.width / 2;
    final inner = outer / 2.5;
    const points = 5;
    for (var i = 0; i < points * 2; i++) {
      final radius = i.isEven ? outer : inner;
      final angle = (math.pi / points) * i - math.pi / 2;
      final point = Offset(
        outer + radius * math.cos(angle),
        outer + radius * math.sin(angle),
      );
      i == 0
          ? path.moveTo(point.dx, point.dy)
          : path.lineTo(point.dx, point.dy);
    }
    return path..close();
  }
}
