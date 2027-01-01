import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/bars/domain/usecases/bar_usecase.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

Future<bool> confirmCartVenue(
  BuildContext context, {
  required int barId,
  required String barName,
  required String itemName,
}) async {
  final resolved = await context.read<CartBloc>().resolveFor(barId);
  if (!context.mounted) return false;
  if (resolved == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context)!.cart_load_error)),
    );
    return false;
  }
  if (resolved is! CartLoaded || resolved.cart.items.isEmpty) return true;
  final cartVenue = resolved.cart.venueId ?? resolved.barId;
  if (cartVenue == null || cartVenue == barId) return true;

  final cartVenueName = await _venueName(cartVenue);
  if (!context.mounted) return false;
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.dobarColors.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      side: BorderSide(color: context.hubBorder),
    ),
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (_) => SwitchVenueSheet(
      itemCount: resolved.cart.items.length,
      cartVenueName: cartVenueName,
      newVenueName: barName,
      itemName: itemName,
    ),
  );
  return confirmed ?? false;
}

Future<String?> _venueName(int barId) async {
  final checkin = getItInjector<CheckinBloc>().state.activeCheckin;
  if (checkin != null && checkin.barId == barId) return checkin.barName;
  final result = await getItInjector<BarUsecase>().getBar(barId);
  return result.fold((_) => null, (bar) => bar.name.isEmpty ? null : bar.name);
}

class SwitchVenueSheet extends StatelessWidget {
  const SwitchVenueSheet({
    super.key,
    required this.itemCount,
    required this.cartVenueName,
    required this.newVenueName,
    required this.itemName,
  });

  final int itemCount;
  final String? cartVenueName;
  final String newVenueName;
  final String itemName;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final items = l10n.cart_items(itemCount);
    final venue = cartVenueName;
    final body = venue == null
        ? l10n.cart_switch_body_unnamed(items, itemName, newVenueName)
        : l10n.cart_switch_body(items, venue, itemName, newVenueName);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(25, 13, 25, 25),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 35,
              height: 4,
              decoration: BoxDecoration(
                color: context.dobarColors.labelSecondary.withValues(
                  alpha: 0.4,
                ),
                borderRadius: BorderRadius.circular(BarzRadii.full),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 55,
                height: 55,
                decoration: BoxDecoration(
                  color: context.dobarColors.buttonPrimary.withValues(
                    alpha: 0.1,
                  ),
                  borderRadius: BorderRadius.circular(BarzRadii.xl),
                  border: Border.all(
                    color: context.dobarColors.buttonPrimary.withValues(
                      alpha: 0.3,
                    ),
                  ),
                ),
                child: Icon(
                  LucideIcons.shopping_cart,
                  size: 26,
                  color: context.hubAccent,
                ),
              ),
              HubIconButton(
                icon: LucideIcons.x,
                tooltip: l10n.close,
                onPressed: () => Navigator.pop(context, false),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Semantics(
            header: true,
            child: Text(
              l10n.cart_switch_title,
              style: context.hubHeading(26, spacing: -0.5),
            ),
          ),
          const SizedBox(height: 20),
          Text.rich(
            emphasize(body, [
              items,
              ?venue,
              itemName,
              newVenueName,
            ], context.hubText(13, weight: FontWeight.w500)),
            style: context.hubMuted(13).copyWith(height: 1.8),
          ),
          const SizedBox(height: 20),
          HubPrimaryButton(
            label: l10n.cart_switch_confirm,
            onPressed: () => Navigator.pop(context, true),
          ),
          const SizedBox(height: 20),
          HubSecondaryButton(
            label: l10n.cart_switch_keep,
            onPressed: () => Navigator.pop(context, false),
          ),
        ],
      ),
    );
  }
}
