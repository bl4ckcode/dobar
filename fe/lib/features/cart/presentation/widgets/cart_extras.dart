import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/cart/presentation/widgets/hub_motion.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/cart/presentation/widgets/hub_switch.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class CartExtras extends StatefulWidget {
  const CartExtras({super.key, required this.notes});

  final TextEditingController notes;

  @override
  State<CartExtras> createState() => _CartExtrasState();
}

class _CartExtrasState extends State<CartExtras> {
  final _code = TextEditingController();
  bool _couponRejected = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _applyCoupon() {
    if (_code.text.trim().isEmpty) return;
    setState(() => _couponRejected = true);
  }

  InputDecoration _field(String hint) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: context.hubBorder),
    );
    return InputDecoration(
      hintText: hint,
      hintStyle: context.hubMuted(12),
      isDense: true,
      contentPadding: const EdgeInsets.all(12),
      filled: true,
      fillColor: context.dobarColors.background,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(
          color: context.dobarColors.buttonPrimary,
          width: 2,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return HubCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _ExpandRow(
            icon: LucideIcons.ticket,
            title: l10n.cart_coupon,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _code,
                        onSubmitted: (_) => _applyCoupon(),
                        textCapitalization: TextCapitalization.characters,
                        style: context.hubText(12),
                        decoration: _field(l10n.cart_coupon_hint),
                      ),
                    ),
                    const SizedBox(width: BarzSpacing.sm),
                    HubPrimaryButton(
                      label: l10n.cart_coupon_apply,
                      fontSize: 11,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 10,
                      ),
                      onPressed: _applyCoupon,
                    ),
                  ],
                ),
                if (_couponRejected)
                  Padding(
                    padding: const EdgeInsets.only(top: BarzSpacing.sm),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        l10n.cart_coupon_not_connected,
                        style: context.hubText(11, color: context.hubError),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: context.hubBorder),
          _ExpandRow(
            icon: LucideIcons.notebook_pen,
            title: l10n.cart_notes_label,
            initiallyExpanded: widget.notes.text.isNotEmpty,
            child: TextField(
              controller: widget.notes,
              maxLines: 2,
              style: context.hubText(12),
              decoration: _field(l10n.cart_notes_hint),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpandRow extends StatefulWidget {
  const _ExpandRow({
    required this.icon,
    required this.title,
    required this.child,
    this.initiallyExpanded = false,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final bool initiallyExpanded;

  @override
  State<_ExpandRow> createState() => _ExpandRowState();
}

class _ExpandRowState extends State<_ExpandRow> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final muted = context.dobarColors.labelSecondary;
    return Column(
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          child: InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 15),
                child: Row(
                  children: [
                    Icon(widget.icon, size: 18, color: muted),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(widget.title, style: context.hubText(12)),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: orderBadgeMotion(context, 200),
                      child: Icon(
                        LucideIcons.chevron_down,
                        size: 16,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_expanded)
          HubReveal(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 15),
              child: widget.child,
            ),
          ),
      ],
    );
  }
}

class CartBenefits extends StatelessWidget {
  const CartBenefits({
    super.key,
    required this.promotions,
    required this.selectedIds,
    required this.onChanged,
  });

  final List<Promotion> promotions;
  final List<String> selectedIds;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(LucideIcons.sparkles, size: 15, color: colors.labelSecondary),
            const SizedBox(width: BarzSpacing.sm),
            Expanded(
              child: Text(
                l10n.cart_benefits,
                style: context
                    .hubMuted(11)
                    .copyWith(fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
        for (final (index, promotion) in promotions.indexed) ...[
          if (index > 0) Divider(height: 1, color: context.hubBorder),
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          promotion.name,
                          style: context.hubText(11, weight: FontWeight.w500),
                        ),
                        if (promotion.benefit.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              promotion.benefit,
                              style: context.hubMuted(10),
                            ),
                          ),
                      ],
                    ),
                  ),
                  HubSwitch(
                    value: selectedIds.contains(promotion.id),
                    onChanged: (selected) => onChanged([
                      ...selectedIds.where((id) => id != promotion.id),
                      if (selected) promotion.id,
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
