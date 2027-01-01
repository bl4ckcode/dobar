import 'dart:async';
import 'dart:math' as math;

import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/core/services/offline/connectivity_service.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/bars/domain/usecases/bar_usecase.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/cart/presentation/cubit/venue_names_cubit.dart';
import 'package:barz/features/cart/presentation/widgets/widgets.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_state.dart';
import 'package:barz/features/checkin/presentation/checkin_gate.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/bloc/order_bloc.dart';
import 'package:barz/features/orders/presentation/bloc/order_event.dart';
import 'package:barz/features/orders/presentation/bloc/order_state.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_card.dart';
import 'package:barz/features/orders/presentation/widgets/recent_orders.dart';
import 'package:barz/features/payments/presentation/pages/checkout_page.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:go_router/go_router.dart';

class CartPage extends StatefulWidget {
  const CartPage({
    super.key,
    this.mode = CartPageMode.focused,
    this.barId,
    this.onCheckin,
    this.onFindBars,
  });

  final CartPageMode mode;
  final int? barId;
  final VoidCallback? onCheckin;
  final VoidCallback? onFindBars;

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  static const _checkinButtonClearance = 44.0;
  static const _requestTimeout = Duration(seconds: 15);

  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _cart = getItInjector<CartBloc>();
  final _checkin = getItInjector<CheckinBloc>();
  final _activeOrders = getItInjector<ActiveOrderCubit>();
  final _venueNames = VenueNamesCubit(
    (barId) => getItInjector<BarUsecase>().getBar(barId),
  );
  late final OrderBloc? _orders = _isHub ? getItInjector<OrderBloc>() : null;
  late final TextEditingController _notes;
  late bool _checkinKnown = _checkin.state.isCheckedIn;

  StreamSubscription<NetworkStatus>? _connectivity;
  bool _offline = false;
  bool _refreshing = false;
  List<OrderModel>? _loadedOrders;
  bool _ordersFailed = false;
  int _pagedFrom = -1;
  Map<int, double> _prices = const {};
  bool _priceChanged = false;
  bool _revalidated = false;
  int? _configuredVenue;
  late ActiveOrderState _lastActive;

  bool get _isHub => widget.mode == CartPageMode.hub;

  CheckinModel? get _activeCheckin =>
      _checkin.state.isCheckedIn ? _checkin.state.activeCheckin : null;

  @override
  void initState() {
    super.initState();
    _notes = TextEditingController(text: _cart.notes)
      ..addListener(() => _cart.notes = _notes.text);
    _lastActive = _activeOrders.state;
    _watchConnectivity();
    _cart.add(LoadCart(barId: _activeCheckin?.barId ?? widget.barId));
    _orders?.add(const LoadMyOrders());
    unawaited(_activeOrders.refresh());
    unawaited(_refreshCheckin());
    _onCart(_cart.state);
  }

  @override
  void dispose() {
    _connectivity?.cancel();
    _orders?.close();
    _venueNames.close();
    _notes.dispose();
    super.dispose();
  }

  void _watchConnectivity() {
    if (!getItInjector.isRegistered<ConnectivityService>()) return;
    final service = getItInjector<ConnectivityService>();
    _offline = service.isOffline;
    _connectivity = service.statusStream.listen((status) {
      setState(() => _offline = status == NetworkStatus.offline);
      if (!_offline) unawaited(_refreshAll());
    });
  }

  Future<void> _refreshCheckin() async {
    await _checkin.refresh().timeout(_requestTimeout, onTimeout: () => false);
    if (mounted) setState(() => _checkinKnown = true);
  }

  Future<void> _refreshByHand() async {
    if (_refreshing) return;
    _refreshing = true;
    final updated = await _refreshAll();
    _refreshing = false;
    final cart = _cart.state;
    if (!mounted ||
        !updated ||
        _offline ||
        _orders?.state is OrderError ||
        (cart is CartLoaded && cart.cart.syncFailed)) {
      return;
    }
    _showToast(AppLocalizations.of(context)!.cart_refreshed);
  }

  Future<bool> _refreshAll() async {
    _reloadOrders();
    _reloadCart();
    final related = Future.wait([_refreshCheckin(), _activeOrders.refresh()]);
    final settled = await Future.wait([
      _settled(
        _cart.stream,
        (state) => state is! CartLoaded || !state.isLoading,
      ),
      if (_orders case final orders?)
        _settled(
          orders.stream,
          (state) => state is OrdersLoaded || state is OrderError,
        ),
    ]);
    await related;
    return settled.every((done) => done);
  }

  Future<bool> _settled<T>(Stream<T> stream, bool Function(T) done) async {
    try {
      await stream.firstWhere(done).timeout(_requestTimeout);
      return true;
    } on TimeoutException {
      return false;
    } on StateError {
      return false;
    }
  }

  void _reloadCart() {
    final state = _cart.state;
    _cart.add(
      state is CartLoaded && state.cart.items.isNotEmpty
          ? const SyncCart(force: true)
          : LoadCart(barId: _activeCheckin?.barId ?? widget.barId),
    );
  }

  void _reloadOrders() {
    _pagedFrom = -1;
    _orders?.add(const LoadMyOrders());
  }

  void _onCheckin(CheckinState state) {
    if (state.isCheckedIn) _checkinKnown = true;
    _onCart(_cart.state);
    _loadMoreOrders();
  }

  void _onCart(CartState state) {
    if (_notes.text != _cart.notes) _notes.text = _cart.notes;
    final checkin = _activeCheckin;
    if (state is CheckoutSuccess) {
      _prices = const {};
      if (checkin != null && state.result.barId != checkin.barId) {
        _cart.add(LoadCart(barId: checkin.barId));
      }
      return;
    }
    if (state is! CartLoaded) return;

    final items = state.cart.items;
    if (items.isEmpty) {
      _prices = const {};
      _priceChanged = false;
      if (!state.isLoading && checkin != null && state.barId != checkin.barId) {
        _cart.add(LoadCart(barId: checkin.barId));
      }
      return;
    }
    if (items.any((item) {
      final previous = _prices[item.menuItemId];
      return previous != null && (previous - item.unitPrice).abs() > 0.004;
    })) {
      _priceChanged = true;
    }
    _prices = {for (final item in items) item.menuItemId: item.unitPrice};
    if (!_revalidated) {
      _revalidated = true;
      _cart.add(const SyncCart(force: true));
    }

    final venue = state.cart.venueId ?? state.barId;
    if (venue == null) return;
    if (venue != checkin?.barId) unawaited(_venueNames.resolve(venue));
    if (venue != _configuredVenue) {
      _configuredVenue = venue;
      _cart.add(LoadCheckoutConfig(barId: venue));
    }
  }

  void _showCartError(CartError state) => _messenger.currentState?.showSnackBar(
    SnackBar(
      content: Text(state.message),
      backgroundColor: context.hubError,
      behavior: SnackBarBehavior.floating,
    ),
  );

  void _onOrders(OrderState state) {
    setState(() {
      if (state is OrdersLoaded) {
        _loadedOrders = {
          for (final order in state.paginatedOrders.orders) order.id: order,
        }.values.toList();
        _ordersFailed = state.fetchMoreFailed;
      } else if (state is OrderError) {
        _ordersFailed = true;
      }
    });
    _loadMoreOrders();
  }

  void _loadMoreOrders() {
    final state = _orders?.state;
    if (state is! OrdersLoaded ||
        state.hasReachedMax ||
        state.isFetchingMore ||
        state.fetchMoreFailed ||
        state.paginatedOrders.orders.length == _pagedFrom ||
        _hubOrders().recent.length >= HubOrders.recentLimit) {
      return;
    }
    _pagedFrom = state.paginatedOrders.orders.length;
    _orders?.add(const LoadMoreOrders());
  }

  void _onActiveOrder(ActiveOrderState current) {
    final changed = [_lastActive, current];
    _lastActive = current;
    final loaded = _loadedOrders;
    if (loaded == null) return;
    final stale = changed.any((state) {
      final order = state.order;
      if (order == null) return false;
      final listed = loaded.where((item) => item.id == order.id).firstOrNull;
      return listed == null ||
          OrderStatus.fromString(listed.status) != state.status;
    });
    if (stale) _reloadOrders();
  }

  HubOrders _hubOrders() => resolveHubOrders(
    orders: _loadedOrders ?? const [],
    live: _activeOrders.state,
    checkedIn: _activeCheckin != null,
    isActive: _activeOrders.isActiveOrder,
  );

  void _openOrder(int orderId) {
    _activeOrders.markSeen(orderId);
    AppRoute.pushOrder(context, orderId);
  }

  void _openCheckin() {
    final open = widget.onCheckin;
    open == null ? AppRoute.checkin.push<void>(context) : open();
  }

  void _findBars() {
    final open = widget.onFindBars;
    open == null ? AppRoute.pushFind(context) : open();
  }

  void _addMore(int? venueId) {
    if (!_isHub && venueId == widget.barId && context.canPop()) {
      context.pop();
    } else if (venueId != null) {
      AppRoute.pushBar(context, venueId);
    }
  }

  void _changeQuantity(CartItemModel item, int quantity) {
    if (quantity > 0) {
      _cart.add(
        UpdateCartItem(menuItemId: item.menuItemId, quantity: quantity),
      );
      return;
    }
    final state = _cart.state;
    if (state is! CartLoaded) return;
    final venue = item.barId > 0 ? item.barId : state.barId;
    final keepsBar = state.cart.items.length > 1;
    _cart.add(RemoveFromCart(menuItemId: item.menuItemId));
    if (venue == null) return;
    final l10n = AppLocalizations.of(context)!;
    _showToast(
      l10n.cart_item_removed,
      aboveBar: keepsBar,
      actionLabel: l10n.cart_undo,
      onAction: () {
        final current = _cart.state;
        if (current is CartLoaded &&
            current.cart.items.isNotEmpty &&
            (current.cart.venueId ?? current.barId) != venue) {
          return;
        }
        _cart.add(
          AddToCart(
            menuItemId: item.menuItemId,
            barId: venue,
            menuItemName: item.menuItemName,
            quantity: item.quantity,
            unitPrice: item.unitPrice,
            restoreOnly: true,
          ),
        );
      },
    );
  }

  void _showToast(
    String message, {
    bool? aboveBar,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final hasBar = aboveBar ?? _payable(_panel(_cart.state)) != null;
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        hubToast(
          context,
          message: message,
          bottom: BarzSpacing.md + (hasBar ? 0 : _bottomClearance(context)),
          actionLabel: actionLabel,
          onAction: onAction,
        ),
      );
  }

  CartPanel _panel(CartState cart) => resolveCartPanel(
    mode: widget.mode,
    cart: cart,
    checkin: _activeCheckin,
    checkinKnown: _checkinKnown,
  );

  CartPanelItems? _payable(CartPanel panel) =>
      panel is CartPanelItems && panel.editable ? panel : null;

  Future<void> _resumePayment(CheckoutResult result) async {
    final venue = result.barId;
    if (venue == null ||
        !await CheckinGate.ensure(context, venue) ||
        !mounted) {
      return;
    }
    unawaited(
      AppRoute.checkout.push<void>(
        context,
        extra: CheckoutArguments(
          items: [
            for (final item in result.items)
              _checkoutItem(item, item.menuItemId),
          ],
          subtotal: result.total + result.discount,
          total: result.total,
          bundleSavings: result.discount,
          pendingResult: result,
        ),
      ),
    );
  }

  Future<void> _pay(int? venue) async {
    if (venue == null ||
        !await CheckinGate.ensure(context, venue) ||
        !mounted) {
      return;
    }
    final state = _cart.state;
    if (state is! CartLoaded || state.cart.items.isEmpty) return;
    final cart = state.cart;
    final bundle = cart.appliedBundles.firstOrNull;
    final notes = _notes.text.trim();
    unawaited(
      AppRoute.checkout.push<void>(
        context,
        extra: CheckoutArguments(
          items: [for (final item in cart.items) _checkoutItem(item, item.id)],
          subtotal: cart.subtotal,
          total: cart.total,
          bundleSavings: cart.bundleSavings,
          coupon: bundle == null
              ? null
              : Coupon(
                  code: bundle.bundleName,
                  discount: bundle.discountAmount,
                  type: CouponType.fixed,
                ),
          instructions: notes.isEmpty ? null : notes,
          activePromotionIds: state.selectedPromotionIds,
        ),
      ),
    );
  }

  CartItem _checkoutItem(CartItemModel item, int id) => CartItem(
    id: '$id',
    name: item.menuItemName,
    description: '',
    price: item.unitPrice,
    quantity: item.quantity,
  );

  double _bottomClearance(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom +
      (_isHub ? _checkinButtonClearance : 0);

  @override
  Widget build(BuildContext context) => MultiBlocListener(
    listeners: [
      BlocListener<CheckinBloc, CheckinState>(
        bloc: _checkin,
        listenWhen: (previous, current) =>
            previous.activeCheckin != current.activeCheckin,
        listener: (_, state) => setState(() => _onCheckin(state)),
      ),
      BlocListener<CartBloc, CartState>(
        bloc: _cart,
        listener: (_, state) {
          if (state is CartError) {
            _showCartError(state);
          } else {
            setState(() => _onCart(state));
          }
        },
      ),
      BlocListener<ActiveOrderCubit, ActiveOrderState>(
        bloc: _activeOrders,
        listenWhen: (previous, current) =>
            previous.order?.id != current.order?.id ||
            previous.status != current.status,
        listener: (_, state) => _onActiveOrder(state),
      ),
      if (_orders case final orders?)
        BlocListener<OrderBloc, OrderState>(
          bloc: orders,
          listener: (_, state) => _onOrders(state),
        ),
    ],
    child: BlocBuilder<VenueNamesCubit, Map<int, String>>(
      bloc: _venueNames,
      builder: (context, names) =>
          BlocBuilder<ActiveOrderCubit, ActiveOrderState>(
            bloc: _activeOrders,
            builder: (context, _) => BlocBuilder<CartBloc, CartState>(
              bloc: _cart,
              buildWhen: (_, current) => current is! CartError,
              builder: (context, cart) => _buildPage(context, cart, names),
            ),
          ),
    ),
  );

  Widget _buildPage(
    BuildContext context,
    CartState cart,
    Map<int, String> names,
  ) {
    final checkin = _activeCheckin;
    final panel = _panel(cart);
    final orders = _hubOrders();
    final payable = _payable(panel);
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: context.dobarColors.background,
        bottomNavigationBar: payable == null
            ? null
            : CheckoutBar(
                cart: payable.state.cart,
                isUpdating: payable.state.isLoading,
                bottomClearance: _bottomClearance(context),
                onPay: () => _pay(payable.venueId),
              ),
        body: SafeArea(
          bottom: false,
          child: _buildScroll(context, panel, orders, checkin, names),
        ),
      ),
    );
  }

  Widget _buildScroll(
    BuildContext context,
    CartPanel panel,
    HubOrders orders,
    CheckinModel? checkin,
    Map<int, String> names,
  ) {
    final bottom = _payable(panel) != null
        ? BarzSpacing.xl
        : BarzSpacing.xl + _bottomClearance(context);
    final gutter = math.max(
      context.hubGutter,
      (MediaQuery.sizeOf(context).width - 552) / 2,
    );
    final scroll = SingleChildScrollView(
      primary: true,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, panel, checkin, names),
          for (final section in _sections(
            context,
            panel,
            orders,
            checkin,
            names,
          )) ...[section, const SizedBox(height: 28)],
        ],
      ),
    );
    if (!_isHub) return scroll;
    return RefreshIndicator(
      color: context.dobarColors.buttonOnPrimary,
      backgroundColor: context.dobarColors.buttonPrimary,
      onRefresh: _refreshByHand,
      child: scroll,
    );
  }

  String? _nameOf(
    int? venueId,
    CheckinModel? checkin,
    Map<int, String> names,
  ) => venueId == null
      ? null
      : venueId == checkin?.barId
      ? checkin?.barName
      : names[venueId];

  Widget _buildHeader(
    BuildContext context,
    CartPanel panel,
    CheckinModel? checkin,
    Map<int, String> names,
  ) {
    final l10n = AppLocalizations.of(context)!;
    if (_isHub) {
      return CartHubHeader(
        title: checkin == null && _checkinKnown
            ? l10n.cart_orders_title
            : l10n.cart_hub_title,
        subtitle: checkin == null ? null : CheckinContextLine(checkin: checkin),
        onRefresh: _refreshByHand,
      );
    }
    final details = switch (panel) {
      CartPanelItems(:final state, :final venueId) => [
        ?_nameOf(venueId, checkin, names),
        l10n.cart_items(state.cart.items.length),
      ],
      CartPanelUnpaid(:final result) => [
        ?_nameOf(result.barId, checkin, names),
      ],
      _ => const <String>[],
    };
    return CartHubHeader(
      title: l10n.cart_title,
      subtitle: details.isEmpty
          ? null
          : Text(details.join(' · '), style: context.hubMuted(12)),
      onBack: () =>
          context.canPop() ? context.pop() : AppRoute.home.go(context),
    );
  }

  List<Widget> _sections(
    BuildContext context,
    CartPanel panel,
    HubOrders orders,
    CheckinModel? checkin,
    Map<int, String> names,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final hero = orders.hero;
    final ordersState = _orders?.state;
    final ordersSettled =
        _loadedOrders != null &&
        !(ordersState is OrdersLoaded && ordersState.isFetchingMore);
    final ordersFailed = _ordersFailed;
    final nothing =
        _isHub &&
        ordersSettled &&
        !ordersFailed &&
        orders.isEmpty &&
        (panel is CartPanelHidden || panel is CartPanelEmpty);

    final offline = HubNotice(
      message: l10n.cart_offline,
      icon: LucideIcons.wifi_off,
    );
    if (_isHub && !_checkinKnown) {
      return [if (_offline) offline, const HubSkeleton(leadingHeight: 150)];
    }
    return [
      if (_offline) offline,
      if (hero != null)
        _isHub
            ? ActiveOrderCard(
                entry: hero,
                onTap: () => _openOrder(hero.order.id),
              )
            : ActiveOrderStrip(
                entry: hero,
                onTap: () => _openOrder(hero.order.id),
              ),
      if (_isHub && orders.others.isNotEmpty)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.orders_other_active,
                style: context
                    .hubHeading(14)
                    .copyWith(fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(height: 10),
            OrderRows(orders: orders.others, onOpen: _openOrder),
          ],
        ),
      if (!nothing) ?_cartSection(context, panel, checkin, names),
      if (nothing)
        HubEmptyState(
          primaryLabel: checkin == null
              ? l10n.checkin_confirm
              : l10n.checkin_browse_menu,
          onPrimary: checkin == null
              ? _openCheckin
              : () => AppRoute.pushBar(context, checkin.barId),
          onFindBars: _findBars,
        ),
      if (_isHub && ordersFailed)
        HubNotice(
          message: l10n.orders_load_error,
          isError: true,
          onRetry: () {
            setState(() => _ordersFailed = false);
            _reloadOrders();
          },
        ),
      if (_isHub && orders.recent.isNotEmpty)
        RecentOrdersSection(
          orders: orders.recent,
          onOpen: _openOrder,
          onSeeAll: () => AppRoute.orders.push<void>(context),
        )
      else if (_isHub && !ordersSettled && !ordersFailed)
        const HubSkeleton(leadingHeight: 150),
    ];
  }

  Widget? _cartSection(
    BuildContext context,
    CartPanel panel,
    CheckinModel? checkin,
    Map<int, String> names,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final menuVenue = checkin?.barId ?? widget.barId;
    return switch (panel) {
      CartPanelHidden() => null,
      CartPanelLoading() => const HubSkeleton(),
      CartPanelFailed() => HubNotice(
        message: l10n.cart_load_error,
        isError: true,
        onRetry: _reloadCart,
      ),
      CartPanelEmpty() => EmptyCartPrompt(
        onOpenMenu: menuVenue == null ? null : () => _addMore(menuVenue),
      ),
      CartPanelUnpaid(:final result) => UnpaidOrderCard(
        result: result,
        onResume: () => _resumePayment(result),
      ),
      CartPanelItems(:final venueId) => CartSection(
        panel: panel,
        checkin: checkin,
        venueName: _nameOf(venueId, checkin, names),
        showHeading: _isHub,
        priceChanged: _priceChanged,
        notes: _notes,
        onQuantityChanged: _changeQuantity,
        onPromotionsChanged: (ids) =>
            _cart.add(UpdateActivePromotions(activePromotionIds: ids)),
        onAddMore: () => _addMore(venueId),
        onCheckin: () {
          if (venueId != null) unawaited(CheckinGate.ensure(context, venueId));
        },
        onOpenCheckinMenu: () {
          if (checkin != null) AppRoute.pushBar(context, checkin.barId);
        },
        onRetry: _reloadCart,
      ),
    };
  }
}
