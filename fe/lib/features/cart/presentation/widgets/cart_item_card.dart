import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:barz/core/design/components/quantity_button.dart';
import 'package:barz/core/design/tokens/colors.dart';
import '../../domain/models/cart_models.dart';

class CartItemCard extends StatefulWidget {
  final CartItem item;
  final ValueChanged<int> onQuantityChanged;
  final VoidCallback onRemove;
  final VoidCallback? onTap;

  const CartItemCard({
    super.key,
    required this.item,
    required this.onQuantityChanged,
    required this.onRemove,
    this.onTap,
  });

  @override
  State<CartItemCard> createState() => _CartItemCardState();
}

class _CartItemCardState extends State<CartItemCard> {
  late final _add = ButtonActivity(_refresh);
  late final _remove = ButtonActivity(_refresh);

  CartItem get item => widget.item;

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _add.dispose();
    _remove.dispose();
    super.dispose();
  }

  void _increase() {
    if (_add.running) return;
    _add.run(() => widget.onQuantityChanged(item.quantity + 1));
  }

  void _decrease() {
    if (_remove.running) return;
    _remove.run(() async {
      // Taking the last one removes the card, so let the spinner show first.
      if (item.quantity == 1) {
        await Future<void>.delayed(ButtonActivity.minSpin);
        if (!mounted) return;
      }
      widget.onQuantityChanged(item.quantity - 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.brightness == Brightness.dark
              ? barzDarkLight
              : surfaceWhite,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: barzDark.withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildImage(),
            const SizedBox(width: 16),
            Expanded(child: _buildContent(context)),
            _buildQuantityControls(context),
          ],
        ),
      ),
    );
  }

  Widget _buildImage() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 80,
        height: 80,
        child: item.imageUrl != null && item.imageUrl!.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: item.imageUrl!,
                fit: BoxFit.cover,
                placeholder: (context, url) => _buildPlaceholder(),
                errorWidget: (context, url, error) => _buildPlaceholder(),
              )
            : _buildPlaceholder(),
      ),
    );
  }

  Widget _buildPlaceholder() {
    return Container(
      color: barzGoldMuted,
      child: const Center(
        child: Icon(Icons.local_bar, color: barzGoldDark, size: 32),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          item.name,
          style: TextStyle(
            color: isDark ? textOnDark : textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 4),
        Text(
          item.description,
          style: TextStyle(
            color: isDark ? const Color(0xFFB0B0B0) : textSecondary,
            fontSize: 13,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
        Text(
          '\$${item.price.toStringAsFixed(2)}',
          style: TextStyle(
            color: isDark
                ? barzGold
                : Colors.black, // Explicit black for light mode
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _buildQuantityControls(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        GestureDetector(
          onTap: widget.onRemove,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(
              Icons.delete_outline,
              size: 20,
              color: isDark ? const Color(0xFFB0B0B0) : textSecondary,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildActionButton(
              icon: Icons.remove,
              onTap: _decrease,
              loading: _remove.spinning,
              filled: false,
              isDark: isDark,
            ),
            SizedBox(
              width: 32,
              child: Center(
                child: Text(
                  '${item.quantity}',
                  style: TextStyle(
                    color: isDark ? textOnDark : textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            _buildActionButton(
              icon: Icons.add,
              onTap: _increase,
              loading: _add.spinning,
              filled: true,
              isDark: isDark,
            ),
          ],
        ),
      ],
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
          : (isDark
                ? const Color(0xFF444444)
                : Colors.grey.withValues(alpha: 0.3)),
      foreground: filled ? barzDark : (isDark ? Colors.white : barzDark),
    );
  }
}
