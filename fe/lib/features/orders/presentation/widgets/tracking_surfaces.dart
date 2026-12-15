import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/core/design/tokens/dobar_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

/// Visual language of the order tracking screen (glass panels, gold
/// gradients, success glow), resolved for the current brightness.
class TrackingStyle {
  final bool isDark;
  final Color foreground;
  final Color mutedForeground;
  final Color muted;
  final Color border;
  final Color glass;
  final Color glassBorder;
  final Color success;
  final List<BoxShadow> elegantShadow;

  const TrackingStyle._({
    required this.isDark,
    required this.foreground,
    required this.mutedForeground,
    required this.muted,
    required this.border,
    required this.glass,
    required this.glassBorder,
    required this.success,
    required this.elegantShadow,
  });

  factory TrackingStyle.of(BuildContext context) {
    final dark = context.isDark;
    final colors = context.dobarColors;
    return TrackingStyle._(
      isDark: dark,
      foreground: colors.labelPrimary,
      mutedForeground: dark ? const Color(0xFF999999) : const Color(0xFF666666),
      muted: dark ? const Color(0xFF1C1C1C) : const Color(0xFFF0F0F0),
      border: dark ? const Color(0xFF242424) : const Color(0xFFE0E0E0),
      glass: dark
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.white.withValues(alpha: 0.6),
      glassBorder: dark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.08),
      success: dark ? barzSuccessOnDark : barzSuccessOnLight,
      elegantShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.6 : 0.15),
          blurRadius: 60,
          spreadRadius: -20,
          offset: const Offset(0, 20),
        ),
      ],
    );
  }

  /// Gold → amber diagonal used by stage dots and the table badge.
  static const LinearGradient goldGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [barzGold, barzGoldGradientEnd],
  );

  /// Horizontal fill of the progress track.
  static const LinearGradient lineGradient = LinearGradient(
    colors: [barzGold, barzGoldLight, barzGold],
  );

  static List<BoxShadow> glow(Color color, {double strength = 0.35}) => [
    BoxShadow(color: color.withValues(alpha: strength), blurRadius: 40),
  ];

  /// Space Grotesk, tightly tracked: the screen's display face.
  static TextStyle display({
    double fontSize = 16,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
    double? height,
  }) => GoogleFonts.spaceGrotesk(
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    height: height,
    letterSpacing: fontSize * -0.03,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// Small uppercase caption with wide tracking (`tracking-[0.2em]`).
  TextStyle caption({
    double fontSize = 10,
    double tracking = 0.2,
    Color? color,
  }) => TextStyle(
    fontSize: fontSize,
    letterSpacing: fontSize * tracking,
    color: color ?? mutedForeground,
  );
}

/// Translucent blurred-look card with a hairline border.
class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool elevated;
  final Color? borderColor;
  final Color? color;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = 16,
    this.elevated = false,
    this.borderColor,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final style = TrackingStyle.of(context);
    final panel = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? style.glass,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? style.glassBorder),
      ),
      child: child,
    );
    if (!elevated) return panel;
    return CustomPaint(
      painter: _OuterShadowPainter(style.elegantShadow, radius),
      child: panel,
    );
  }
}

/// Paints shadows only outside the rounded box, like CSS `box-shadow`, so
/// they do not darken a translucent panel from underneath.
class _OuterShadowPainter extends CustomPainter {
  final List<BoxShadow> shadows;
  final double radius;

  const _OuterShadowPainter(this.shadows, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    canvas.save();
    canvas.clipPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(box.outerRect.inflate(200)),
        Path()..addRRect(box),
      ),
    );
    for (final shadow in shadows) {
      canvas.drawRRect(
        box.shift(shadow.offset).inflate(shadow.spreadRadius),
        shadow.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterShadowPainter oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.shadows != shadows;
}

/// Whether decorative motion should run (OS "reduce motion" switches it off).
bool trackingMotionEnabled(BuildContext context) =>
    !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);

extension TrackingEntrance on Widget {
  /// Fade in while sliding from [offset] (logical px), like framer-motion's
  /// `initial={{opacity: 0, y}}`. No-op when motion is disabled.
  Widget entrance(
    BuildContext context, {
    Duration delay = Duration.zero,
    Duration duration = const Duration(milliseconds: 500),
    double dy = 16,
    double dx = 0,
  }) {
    if (!trackingMotionEnabled(context)) return this;
    return animate(delay: delay)
        .fadeIn(duration: duration, curve: Curves.easeOut)
        .move(
          begin: Offset(dx, dy),
          end: Offset.zero,
          duration: duration,
          curve: Curves.easeOut,
        );
  }
}

/// A dot with an expanding, fading halo (`animate-ping`).
class PingDot extends StatelessWidget {
  final Color color;
  final double size;

  const PingDot({super.key, required this.color, this.size = 8});

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (trackingMotionEnabled(context))
            Positioned.fill(
              child:
                  Container(
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.75),
                          shape: BoxShape.circle,
                        ),
                      )
                      .animate(onPlay: (c) => c.repeat())
                      .scale(
                        begin: const Offset(1, 1),
                        end: const Offset(2, 2),
                        duration: 1.seconds,
                        curve: const Cubic(0, 0, 0.2, 1),
                      )
                      .fadeOut(
                        duration: 1.seconds,
                        curve: const Cubic(0, 0, 0.2, 1),
                      ),
            ),
          dot,
        ],
      ),
    );
  }
}

/// Soft ring that breathes out from behind the active stage dot.
class PulseRing extends StatelessWidget {
  final Color color;
  final double size;

  const PulseRing({super.key, required this.color, required this.size});

  @override
  Widget build(BuildContext context) {
    if (!trackingMotionEnabled(context)) return const SizedBox.shrink();
    return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.4),
            shape: BoxShape.circle,
          ),
        )
        .animate(onPlay: (c) => c.repeat())
        .scale(
          begin: const Offset(0.8, 0.8),
          end: const Offset(1.6, 1.6),
          duration: 2.seconds,
          curve: const Cubic(0.4, 0, 0.6, 1),
        )
        .fade(
          begin: 0.8,
          end: 0,
          duration: 2.seconds,
          curve: const Cubic(0.4, 0, 0.6, 1),
        );
  }
}

/// A bright band sweeping along a filled track every 3 s (`shimmer-line`).
class ShimmerSweep extends StatelessWidget {
  final Axis axis;

  const ShimmerSweep({super.key, this.axis = Axis.horizontal});

  @override
  Widget build(BuildContext context) {
    if (!trackingMotionEnabled(context)) return const SizedBox.shrink();
    final horizontal = axis == Axis.horizontal;
    final band = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: horizontal ? Alignment.centerLeft : Alignment.topCenter,
          end: horizontal ? Alignment.centerRight : Alignment.bottomCenter,
          colors: [
            barzGoldLight.withValues(alpha: 0),
            barzGoldLight.withValues(alpha: 0.85),
            barzGoldLight.withValues(alpha: 0),
          ],
        ),
      ),
    );
    // translate -100% → 100% over the first 60% of a 3 s loop, then rest.
    return ClipRect(
      child: band
          .animate(onPlay: (c) => c.repeat())
          .custom(
            duration: 3.seconds,
            builder: (context, value, child) {
              final t = Curves.easeInOut.transform((value / 0.6).clamp(0, 1));
              final shift = -1 + 2 * t;
              return FractionalTranslation(
                translation: horizontal ? Offset(shift, 0) : Offset(0, shift),
                child: child,
              );
            },
          ),
    );
  }
}
