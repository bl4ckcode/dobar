import 'package:barz/features/checkin/presentation/checkin_gate.dart';
import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart'
    as cart_event;
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/payments/presentation/pages/checkout_page.dart'; // For CheckoutArguments
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_event.dart'
    as checkin_event;
import 'package:barz/features/checkin/presentation/bloc/checkin_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/l10n/app_localizations.dart';
import '../widgets/cart_item_card.dart';
import '../widgets/coupon_input_section.dart';
import '../widgets/active_promotions_section.dart';
import '../widgets/order_summary_section.dart';
import 'package:barz/core/presentation/widgets/barz_loading_widget.dart';
import 'package:barz/core/theme/theme_cubit.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';

class CartPage extends StatefulWidget {
  final int? barId;
  final bool showBackButton;

  final VoidCallback? onPendingBack;

  const CartPage({
    super.key,
    this.barId,
    this.showBackButton = true,
    this.onPendingBack,
  });

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  @override
  void initState() {
    super.initState();
    getItInjector<CartBloc>().add(cart_event.LoadCart(barId: widget.barId));
    getItInjector<CheckinBloc>().add(const checkin_event.LoadActiveCheckin());
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: getItInjector<CartBloc>()),
        BlocProvider.value(value: getItInjector<CheckinBloc>()),
      ],
      child: _CartPageContent(
        showBackButton: widget.showBackButton,
        barId: widget.barId,
        onPendingBack: widget.onPendingBack,
      ),
    );
  }
}

class _CartPageContent extends StatefulWidget {
  final bool showBackButton;
  final int? barId;
  final VoidCallback? onPendingBack;

  const _CartPageContent({
    required this.showBackButton,
    this.barId,
    this.onPendingBack,
  });

  @override
  State<_CartPageContent> createState() => _CartPageContentState();
}

class _CartPageContentState extends State<_CartPageContent> {
  final _instructionsController = TextEditingController();

  int? _lastLoadedBarId;
  int? _gateAttemptedBarId;
  CartModel? _lastLoadedCart;

  @override
  void dispose() {
    _instructionsController.dispose();
    super.dispose();
  }

  void _listenToCartState(BuildContext context, CartState state) {
    if (state is CartLoaded) {
      _lastLoadedCart = state.cart;
    }

    if (state is CartError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(state.message), backgroundColor: errorRed),
      );
    }

    if (state is CartLoaded &&
        state.cart.items.isNotEmpty &&
        state.barId != null &&
        (state.locationConfig == null || _lastLoadedBarId != state.barId)) {
      final barId = state.barId!;
      _lastLoadedBarId = barId;
      context.read<CartBloc>().add(cart_event.LoadCheckoutConfig(barId: barId));
    }
  }

  Future<void> _handleCheckout(BuildContext context) async {
    final state = context.read<CartBloc>().state;
    if (state is! CartLoaded) return;
    final venue = state.barId ?? state.cart.items.firstOrNull?.barId;
    if (venue == null ||
        !await CheckinGate.ensure(context, venue) ||
        !context.mounted) {
      return;
    }

    _proceedToCheckout(context, state.cart);
  }

  void _proceedToCheckout(BuildContext context, CartModel cart) {
    final items = cart.items
        .map(
          (item) => CartItem(
            id: item.id.toString(),
            name: item.menuItemName,
            description: '',
            price: item.unitPrice,
            quantity: item.quantity,
          ),
        )
        .toList();

    Coupon? coupon;
    if (cart.appliedBundles.isNotEmpty) {
      coupon = Coupon(
        code: cart.appliedBundles.first.bundleName,
        discount: cart.appliedBundles.first.discountAmount,
        type: CouponType.fixed,
      );
    }

    final args = CheckoutArguments(
      items: items,
      subtotal: cart.subtotal,
      total: cart.total,
      bundleSavings: cart.bundleSavings,
      coupon: coupon,
      instructions: _instructionsController.text.isNotEmpty
          ? _instructionsController.text
          : null,
      activePromotionIds: (context.read<CartBloc>().state is CartLoaded)
          ? (context.read<CartBloc>().state as CartLoaded).selectedPromotionIds
          : [],
    );

    context.push(AppRoute.checkout.path, extra: args);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: isDark ? barzDark : Colors.white,
      body: BlocListener<CartBloc, CartState>(
        listener: _listenToCartState,
        child: BlocBuilder<CheckinBloc, CheckinState>(
          builder: (context, checkinState) {
            return BlocBuilder<CartBloc, CartState>(
              builder: (context, state) {
                return state.maybeWhen(
                  loading: () => (_lastLoadedCart == null)
                      ? const BarzLoadingWidget()
                      : _buildCartStack(context, state, isDark, l10n),
                  loaded:
                      (
                        cart,
                        barId,
                        locationConfig,
                        activePromotions,
                        selectedPromotionIds,
                        spotAvailability,
                        isLoading,
                        version,
                        lastSyncTimestamp,
                      ) {
                        _lastLoadedCart = cart;
                        if (cart.items.isEmpty) {
                          return _buildEmptyState(
                            context,
                            isDark,
                            widget.showBackButton,
                          );
                        }
                        final venue = barId ?? cart.items.first.barId;
                        if (!checkinState.isCheckedIn ||
                            checkinState.activeCheckin?.barId != venue) {
                          if (widget.showBackButton &&
                              _gateAttemptedBarId != venue) {
                            _gateAttemptedBarId = venue;
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) CheckinGate.ensure(context, venue);
                            });
                          }
                          return _checkinRequired(context, venue, l10n);
                        }
                        return _buildCartStack(context, state, isDark, l10n);
                      },
                  checkoutSuccess: (result) {
                    _lastLoadedCart = null;
                    return Scaffold(
                      backgroundColor: isDark ? barzDark : Colors.white,
                      appBar: AppBar(
                        title: Text(l10n.cart_title),
                        automaticallyImplyLeading: false,
                        leading: BackButton(
                          onPressed:
                              widget.onPendingBack ??
                              () {
                                if (context.canPop()) {
                                  context.pop();
                                } else {
                                  AppRoute.home.go(context);
                                }
                              },
                        ),
                      ),
                      body: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(l10n.checkout_pending_order),
                              const SizedBox(height: 16),
                              FilledButton(
                                onPressed: () async {
                                  final venue = result.barId;
                                  if (venue == null ||
                                      !await CheckinGate.ensure(
                                        context,
                                        venue,
                                      ) ||
                                      !context.mounted) {
                                    return;
                                  }
                                  context.push(
                                    AppRoute.checkout.path,
                                    extra: CheckoutArguments(
                                      items: result.items
                                          .map(
                                            (item) => CartItem(
                                              id: item.menuItemId.toString(),
                                              name: item.menuItemName,
                                              description: '',
                                              price: item.unitPrice,
                                              quantity: item.quantity,
                                            ),
                                          )
                                          .toList(),
                                      subtotal: result.total + result.discount,
                                      total: result.total,
                                      bundleSavings: result.discount,
                                      pendingResult: result,
                                    ),
                                  );
                                },
                                child: Text(l10n.checkout_resume_payment),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                  orElse: () =>
                      (_lastLoadedCart != null &&
                          _lastLoadedCart!.items.isNotEmpty)
                      ? _buildCartStack(context, state, isDark, l10n)
                      : _buildEmptyState(
                          context,
                          isDark,
                          widget.showBackButton,
                        ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _checkinRequired(
    BuildContext context,
    int barId,
    AppLocalizations l10n,
  ) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.checkin_required_order),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => CheckinGate.ensure(context, barId),
            child: Text(l10n.checkin_confirm_cta),
          ),
        ],
      ),
    ),
  );

  Widget _buildCartStack(
    BuildContext context,
    CartState state,
    bool isDark,
    AppLocalizations l10n,
  ) {
    final cart = _lastLoadedCart!;

    Coupon? displayedCoupon;
    if (cart.appliedBundles.isNotEmpty) {
      final bundle = cart.appliedBundles.first;
      displayedCoupon = Coupon(
        code: bundle.bundleName,
        discount: bundle.discountAmount,
        type: CouponType.fixed,
      );
    }

    return Stack(
      children: [
        SafeArea(
          child: Column(
            children: [
              BlocSelector<CartBloc, CartState, int>(
                selector: (state) => state.maybeWhen(
                  loaded:
                      (
                        cart,
                        barId,
                        locationConfig,
                        activePromotions,
                        selectedPromotionIds,
                        spotAvailability,
                        isLoading,
                        version,
                        lastSyncTimestamp,
                      ) => cart.items.length,
                  orElse: () => _lastLoadedCart?.items.length ?? 0,
                ),
                builder: (context, itemCount) {
                  return _buildHeader(
                    context,
                    isDark,
                    itemCount,
                    widget.showBackButton,
                  );
                },
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 320),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      const _CartItemsList(),
                      const SizedBox(height: 16),
                      CouponInputSection(
                        appliedCoupon: displayedCoupon,
                        onApplyCoupon: (code) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(l10n.cart_coupon_not_connected),
                            ),
                          );
                          return false;
                        },
                        onRemoveCoupon: () {},
                      ),
                      const SizedBox(height: 16),
                      const _ActivePromotions(),
                      const SizedBox(height: 16),
                      _buildNotesSection(context, isDark),
                      const SizedBox(height: 48),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const _CartSummary(),
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context,
    bool isDark,
    int itemCount,
    bool showBack,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          if (showBack && context.canPop()) ...[
            GestureDetector(
              onTap: () => context.pop(),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isDark ? barzDarkLight : surfaceWhite,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.arrow_back,
                  color: isDark ? textOnDark : textPrimary,
                  size: 22,
                ),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: barzGold,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: barzGold.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: const Icon(
              Icons.shopping_bag_outlined,
              color: barzDark,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.cart_title,
                  style: TextStyle(
                    color: isDark ? textOnDark : textPrimary,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  l10n.cart_items(itemCount),
                  style: TextStyle(
                    color: isDark ? const Color(0xFFB0B0B0) : textSecondary,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: () => context.read<ThemeCubit>().toggleTheme(),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: isDark ? barzDarkLight : surfaceWhite,
                borderRadius: BorderRadius.circular(14),
                boxShadow: isDark
                    ? []
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
              ),
              child: Icon(
                isDark ? Icons.wb_sunny_rounded : Icons.nightlight_round,
                color: isDark ? barzGold : barzDark,
                size: 22,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, bool isDark, bool showBack) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.shopping_bag_outlined,
            size: 80,
            color: isDark
                ? const Color(0xFF444444)
                : textTertiary.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 16),
          Text(
            l10n.cart_empty,
            style: TextStyle(
              color: isDark ? const Color(0xFFB0B0B0) : textSecondary,
              fontSize: 16,
            ),
          ),
          if (showBack && widget.barId != null)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: FilledButton.icon(
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    AppRoute.home.go(context);
                  }
                },
                icon: const Icon(Icons.arrow_back),
                label: Text(l10n.cart_go_back),
                style: FilledButton.styleFrom(
                  backgroundColor: barzGold,
                  foregroundColor: barzDark,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNotesSection(BuildContext context, bool isDark) {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? barzDarkLight : surfaceWhite,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: barzDark.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: TextField(
        controller: _instructionsController,
        decoration: InputDecoration(
          labelText: l10n.cart_notes_label,
          hintText: l10n.cart_notes_hint,
          filled: true,
          fillColor: isDark ? barzDark : surfaceMuted,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          prefixIcon: const Icon(Icons.comment),
        ),
        maxLines: 2,
      ),
    );
  }
}

class _CartItemsList extends StatelessWidget {
  const _CartItemsList();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<CartBloc, CartState, List<CartItemModel>>(
      selector: (state) => state.maybeWhen(
        loaded:
            (
              cart,
              barId,
              locationConfig,
              activePromotions,
              selectedPromotionIds,
              spotAvailability,
              isLoading,
              version,
              lastSyncTimestamp,
            ) => cart.items,
        orElse: () => [],
      ),
      builder: (context, items) {
        return ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            final uiItem = CartItem(
              id: item.menuItemId.toString(),
              name: item.menuItemName,
              description: '',
              price: item.unitPrice,
              quantity: item.quantity,
              imageUrl: null,
            );
            return CartItemCard(
              key: ValueKey(uiItem.id),
              item: uiItem,
              onQuantityChanged: (qty) {
                final menuItemId = int.parse(uiItem.id);
                if (qty < 1) {
                  context.read<CartBloc>().add(
                    cart_event.RemoveFromCart(menuItemId: menuItemId),
                  );
                } else {
                  context.read<CartBloc>().add(
                    cart_event.UpdateCartItem(
                      menuItemId: menuItemId,
                      quantity: qty,
                    ),
                  );
                }
              },
              onRemove: () => context.read<CartBloc>().add(
                cart_event.RemoveFromCart(menuItemId: int.parse(uiItem.id)),
              ),
            );
          },
        );
      },
    );
  }
}

class _ActivePromotions extends StatelessWidget {
  const _ActivePromotions();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      CartBloc,
      CartState,
      ({List<Promotion> list, List<String> selected})
    >(
      selector: (state) => state.maybeWhen(
        loaded:
            (
              cart,
              barId,
              locationConfig,
              activePromotions,
              selectedPromotionIds,
              spotAvailability,
              isLoading,
              version,
              lastSyncTimestamp,
            ) => (list: activePromotions, selected: selectedPromotionIds),
        orElse: () => (list: [], selected: []),
      ),
      builder: (context, data) {
        if (data.list.isEmpty) return const SizedBox.shrink();

        return Column(
          children: [
            ActivePromotionsSection(
              promotions: data.list,
              selectedIds: data.selected.toSet(),
              onToggle: (id, isActive) {
                final currentIds = data.selected.toSet();
                if (isActive) {
                  currentIds.add(id);
                } else {
                  currentIds.remove(id);
                }
                context.read<CartBloc>().add(
                  cart_event.UpdateActivePromotions(
                    activePromotionIds: currentIds.toList(),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
          ],
        );
      },
    );
  }
}

class _CartSummary extends StatefulWidget {
  const _CartSummary();

  @override
  State<_CartSummary> createState() => _CartSummaryState();
}

class _CartSummaryState extends State<_CartSummary> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CartBloc, CartState>(
      buildWhen: (prev, curr) {
        if (prev is! CartLoaded || curr is! CartLoaded) return true;
        return prev.cart.total != curr.cart.total ||
            prev.cart.discount != curr.cart.discount ||
            prev.isLoading != curr.isLoading ||
            prev.cart.items.length != curr.cart.items.length;
      },
      builder: (context, state) {
        if (state is! CartLoaded) return const SizedBox.shrink();

        final cart = state.cart;
        final items = cart.items;
        final uiItems = items
            .map(
              (item) => CartItem(
                id: item.menuItemId.toString(),
                name: item.menuItemName,
                description: '',
                price: item.unitPrice,
                quantity: item.quantity,
                imageUrl: null,
              ),
            )
            .toList();

        Coupon? displayedCoupon;
        if (cart.appliedBundles.isNotEmpty) {
          final bundle = cart.appliedBundles.first;
          displayedCoupon = Coupon(
            code: bundle.bundleName,
            discount: bundle.discountAmount,
            type: CouponType.fixed,
          );
        }

        return Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: BlocBuilder<SessionBloc, SessionState>(
            buildWhen: (previous, current) {
              final prevPro = previous is SessionReady
                  ? previous.session.user.isPro
                  : false;
              final currPro = current is SessionReady
                  ? current.session.user.isPro
                  : false;
              return prevPro != currPro;
            },
            builder: (context, sessionState) {
              final isPro = sessionState is SessionReady
                  ? sessionState.session.user.isPro
                  : false;
              return OrderSummarySection(
                items: uiItems,
                coupon: displayedCoupon,
                promotions: state.activePromotions,
                overrideTotal: cart.total,
                overrideDiscount: cart.discount > 0 ? cart.discount : null,
                isPro: isPro,
                proCouponAllowance: cart.proCouponAllowance,
                cashbackPreview: cart.cashbackEarned,
                acceptedPromotionIds: cart.acceptedPromotionIds
                    .map((e) => e.toString())
                    .toList(),
                onCheckout: () {
                  final st = context
                      .findAncestorStateOfType<_CartPageContentState>();
                  st?._handleCheckout(context);
                },
                isLoading: state.isLoading,
                isExpanded: _isExpanded,
                onToggle: () {
                  setState(() {
                    _isExpanded = !_isExpanded;
                  });
                },
              );
            },
          ),
        );
      },
    );
  }
}
