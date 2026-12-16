import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/features/orders/presentation/widgets/tracking_surfaces.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

/// Table badge plus "Call waiter" / "Directions": stacked on phones, one row
/// of three from 640 px.
class VenueTableInfo extends StatelessWidget {
  final String tableNumber;
  final VoidCallback onCallWaiter;
  final VoidCallback onDirections;

  const VenueTableInfo({
    super.key,
    required this.tableNumber,
    required this.onCallWaiter,
    required this.onDirections,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = TrackingStyle.of(context);
    final table = _TableCard(
      tableNumber: tableNumber,
      style: style,
      l10n: l10n,
    );
    final callWaiter = _OutlineAction(
      icon: LucideIcons.bell_ring,
      label: l10n.order_call_waiter,
      onTap: onCallWaiter,
      style: style,
    );
    final directions = _OutlineAction(
      icon: LucideIcons.map_pin,
      label: l10n.order_directions,
      onTap: onDirections,
      style: style,
    );

    if (MediaQuery.sizeOf(context).width < 640) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          table,
          const SizedBox(height: 12),
          callWaiter,
          const SizedBox(height: 12),
          directions,
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: table),
          const SizedBox(width: 12),
          Expanded(child: callWaiter),
          const SizedBox(width: 12),
          Expanded(child: directions),
        ],
      ),
    );
  }
}

class _TableCard extends StatelessWidget {
  final String tableNumber;
  final TrackingStyle style;
  final AppLocalizations l10n;

  const _TableCard({
    required this.tableNumber,
    required this.style,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              gradient: TrackingStyle.goldGradient,
              borderRadius: BorderRadius.circular(12),
              boxShadow: TrackingStyle.glow(barzGold),
            ),
            child: const Icon(
              LucideIcons.layout_grid,
              size: 20,
              color: barzDark,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.order_table.toUpperCase(), style: style.caption()),
                const SizedBox(height: 2),
                Text(
                  tableNumber,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TrackingStyle.display(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: style.foreground,
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OutlineAction extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final TrackingStyle style;

  const _OutlineAction({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.style,
  });

  @override
  State<_OutlineAction> createState() => _OutlineActionState();
}

class _OutlineActionState extends State<_OutlineAction> {
  bool _highlighted = false;

  void _setHighlighted(bool value) {
    if (_highlighted != value) setState(() => _highlighted = value);
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: _setHighlighted,
          onFocusChange: _setHighlighted,
          borderRadius: BorderRadius.circular(16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              color: _highlighted
                  ? barzGold.withValues(alpha: 0.05)
                  : style.glass,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _highlighted
                    ? barzGold.withValues(alpha: 0.4)
                    : style.border.withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              children: [
                Icon(widget.icon, size: 16, color: barzGold),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      color: style.foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
