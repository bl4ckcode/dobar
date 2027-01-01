import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:barz/features/orders/presentation/widgets/tracking_surfaces.dart';
import 'package:flutter/material.dart';

class HubReveal extends StatelessWidget {
  const HubReveal({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: orderBadgeMotion(context, 200),
    curve: Curves.easeOut,
    builder: (context, progress, child) => Opacity(
      opacity: progress,
      child: Transform.translate(
        offset: Offset(0, -3 * (1 - progress)),
        child: child,
      ),
    ),
    child: child,
  );
}

class HubPulse extends StatefulWidget {
  const HubPulse({super.key, required this.child});

  final Widget child;

  @override
  State<HubPulse> createState() => _HubPulseState();
}

class _HubPulseState extends State<HubPulse>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final Animation<double> _opacity = Tween<double>(
    begin: 1,
    end: 0.5,
  ).chain(CurveTween(curve: Curves.ease)).animate(_controller);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!trackingMotionEnabled(context)) {
      _controller.reset();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
