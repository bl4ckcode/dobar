import 'dart:async';

import 'package:flutter/material.dart';
import '../tokens/colors.dart';
import 'quantity_button.dart';

class BarMenuCard extends StatefulWidget {
  final String name;
  final String? description;
  final double price;
  final int quantity;

  /// The tapped button shows a spinner until the returned future completes.
  final FutureOr<void> Function()? onAdd;
  final FutureOr<void> Function()? onRemove;

  const BarMenuCard({
    super.key,
    required this.name,
    this.description,
    required this.price,
    this.quantity = 0,
    this.onAdd,
    this.onRemove,
  });

  @override
  State<BarMenuCard> createState() => _BarMenuCardState();
}

class _BarMenuCardState extends State<BarMenuCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  late final _add = ButtonActivity(_refresh);
  late final _remove = ButtonActivity(_refresh);

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 150),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(
      begin: 1.0,
      end: 1.2,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
  }

  @override
  void dispose() {
    _add.dispose();
    _remove.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleAdd() {
    if (widget.onAdd == null || _add.running) return;
    _controller.forward().then((_) {
      if (mounted) _controller.reverse();
    });
    _add.run(widget.onAdd!);
  }

  void _handleRemove() {
    // At zero the stepper only stays to finish its spinner.
    if (widget.onRemove == null || _remove.running || widget.quantity == 0) {
      return;
    }
    _remove.run(widget.onRemove!);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
      decoration: BoxDecoration(
        color: isDark ? barzDark : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: isDark
                ? barzDarkMuted.withValues(alpha: 0.3)
                : Colors.grey.withValues(alpha: 0.2),
            width: 1,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.name,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : barzDark,
                  ),
                ),
                if (widget.description != null &&
                    widget.description!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    widget.description!,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.6)
                          : barzDark.withValues(alpha: 0.6),
                      height: 1.3,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '\$${widget.price.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: isDark ? barzGold : barzDark,
                ),
              ),
              const SizedBox(width: 12),
              if (widget.quantity > 0 || _remove.spinning)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildActionButton(
                      icon: Icons.remove,
                      onTap: _handleRemove,
                      loading: _remove.spinning,
                      filled: false,
                      isDark: isDark,
                    ),
                    ScaleTransition(
                      scale: _scaleAnimation,
                      child: SizedBox(
                        width: 32,
                        child: Center(
                          child: Text(
                            '${widget.quantity}',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : barzDark,
                            ),
                          ),
                        ),
                      ),
                    ),
                    _buildActionButton(
                      icon: Icons.add,
                      onTap: _handleAdd,
                      loading: _add.spinning,
                      filled: true,
                      isDark: isDark,
                    ),
                  ],
                )
              else
                _buildActionButton(
                  icon: Icons.add,
                  onTap: _handleAdd,
                  loading: _add.spinning,
                  filled: false,
                  isDark: isDark,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required VoidCallback onTap,
    required bool loading,
    required bool filled,
    required bool isDark,
  }) {
    return QuantityButton(
      icon: icon,
      onTap: onTap,
      loading: loading,
      fill: filled ? barzGold : Colors.transparent,
      borderColor: filled
          ? barzGold
          : (isDark ? barzDarkMuted : Colors.grey.withValues(alpha: 0.3)),
      foreground: filled ? barzDark : (isDark ? Colors.white : barzDark),
    );
  }
}
