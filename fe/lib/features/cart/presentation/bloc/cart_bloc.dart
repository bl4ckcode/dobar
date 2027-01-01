import 'dart:async';

import 'package:barz/core/network/error/failures.dart';
import 'package:barz/features/bars/domain/repositories/abstract_bar_repository.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart'
    hide CartItem, Promotion;
import 'package:barz/features/cart/domain/models/cart_models.dart'
    as legacy_models;
import 'package:barz/features/cart/domain/usecases/cart_usecase.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:collection/collection.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:rxdart/rxdart.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';

class CartBloc extends Bloc<CartEvent, CartState> {
  final CartUsecase cartUsecase;
  final AbstractBarRepository barRepository;
  CartSyncRequest? _lastSyncRequest;
  CheckoutResult? pendingCheckout;
  String notes = '';
  int _resetGeneration = 0;

  CartBloc({required this.cartUsecase, required this.barRepository})
    : super(CartInitial()) {
    on<LoadCart>(_onLoadCart);
    on<AddToCart>(_onAddToCart);
    on<UpdateCartItem>(_onUpdateCartItem);
    on<RemoveFromCart>(_onRemoveFromCart);
    on<DecreaseCartItem>(_onDecreaseCartItem);
    on<ClearCart>(_onClearCart);
    on<ResetCart>(_onResetCart);
    on<Checkout>(_onCheckout);
    on<LoadCheckoutConfig>(_onLoadCheckoutConfig);
    on<UpdateActivePromotions>(_onUpdateActivePromotions);
    on<CheckSpotAvailability>(_onCheckSpotAvailability);

    on<SyncCart>(
      _onSyncCart,
      transformer: (events, mapper) {
        return restartable<SyncCart>()(
          events.debounceTime(const Duration(milliseconds: 500)),
          mapper,
        );
      },
    );
  }

  Future<void> _onLoadCart(LoadCart event, Emitter<CartState> emit) async {
    final barId =
        (state is CartLoaded ? (state as CartLoaded).cart.venueId : null) ??
        event.barId ??
        (state is CartLoaded ? (state as CartLoaded).barId : null);

    if (state is CartLoaded) {
      final current = state as CartLoaded;
      if (current.cart.items.isNotEmpty && current.barId == barId) {
        return;
      }
    }

    CartLoaded currentState;
    if (state is CartLoaded) {
      currentState = state as CartLoaded;
    } else {
      currentState = CartLoaded(
        cart: CartModel(
          id: 0,
          userId: 0,
          items: [],
          totalItems: 0,
          subtotal: 0,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
        barId: barId,
      );
    }

    _lastSyncRequest = null;

    emit(currentState.copyWith(isLoading: true, barId: barId));
    // Cart edits bump `version`; metadata-only updates (checkout config,
    // promotions) do not, so they must not discard this load's result.
    final loadingVersion = (state as CartLoaded).version;

    // The state this load may still settle, or null when the cart was edited or
    // replaced meanwhile. A superseded load only clears its own loading flag.
    CartLoaded? settleable() {
      final now = state;
      if (now is CartLoaded && now.version == loadingVersion) return now;
      if (now is CartLoaded && now.isLoading) {
        emit(now.copyWith(isLoading: false));
      }
      return null;
    }

    final itemsInput = currentState.cart.items
        .map(
          (item) => CartItemInput(
            menuItemId: item.menuItemId,
            quantity: item.quantity,
          ),
        )
        .toList();

    final request = CartSyncRequest(
      items: itemsInput,
      activePromotionIds: currentState.selectedPromotionIds,
    );

    try {
      if (currentState.cart.items.isEmpty) {
        final pending = await cartUsecase.getPendingCheckout();
        if (settleable() == null) return;
        pendingCheckout = pending.fold((_) => null, (value) => value);
        if (pendingCheckout != null &&
            (barId == null || barId == pendingCheckout!.barId)) {
          emit(CheckoutSuccess(result: pendingCheckout!));
          return;
        }
      }
      final result = currentState.cart.items.isEmpty
          ? await cartUsecase.getCart()
          : await cartUsecase.syncCart(request);
      final base = settleable();
      if (base == null) return;
      result.fold(
        (failure) => emit(
          base.copyWith(
            isLoading: false,
            barId: barId,
            cart: base.cart.withSyncFailure(),
          ),
        ),
        (serverCart) {
          final resolvedBarId = serverCart.venueId ?? barId;
          // Keep metadata that arrived while loading, unless it belongs to
          // another venue.
          final sameVenue = base.barId == resolvedBarId;
          emit(
            CartLoaded(
              cart: serverCart.copyWith(
                items: [
                  for (final item in serverCart.items)
                    item.barId > 0 ? item : item.copyWith(barId: resolvedBarId),
                ],
              ),
              barId: resolvedBarId,
              locationConfig: sameVenue ? base.locationConfig : null,
              activePromotions: sameVenue ? base.activePromotions : const [],
              selectedPromotionIds: base.selectedPromotionIds,
              version: base.version,
            ),
          );
        },
      );
    } catch (e) {
      final base = settleable();
      if (base == null) return;
      emit(
        base.copyWith(
          isLoading: false,
          barId: barId,
          cart: base.cart.withSyncFailure(),
        ),
      );
    }
  }

  Future<void> _onLoadCheckoutConfig(
    LoadCheckoutConfig event,
    Emitter<CartState> emit,
  ) async {
    if (state is CartLoaded) {
      final currentState = state as CartLoaded;

      if (currentState.locationConfig != null &&
          currentState.barId == event.barId) {
        return;
      }

      final results = await Future.wait([
        barRepository.getLocationConfig(event.barId),
        barRepository.getPromotions(event.barId),
      ]);

      final locationResult = results[0] as Either<Failure, LocationConfig>;
      final promotionsResult =
          results[1] as Either<Failure, List<legacy_models.Promotion>>;

      final latest = state;
      if (latest is! CartLoaded ||
          (latest.barId != null && latest.barId != event.barId)) {
        return;
      }

      LocationConfig? locationConfig = latest.locationConfig;
      List<legacy_models.Promotion> promotions = latest.activePromotions;

      locationResult.fold(
        (failure) => null,
        (config) => locationConfig = config,
      );

      promotionsResult.fold((failure) => null, (promos) => promotions = promos);

      emit(
        latest.copyWith(
          locationConfig: locationConfig,
          activePromotions: promotions,
        ),
      );
    }
  }

  void _onAddToCart(AddToCart event, Emitter<CartState> emit) {
    final existing = state;
    if (event.restoreOnly &&
        existing is CartLoaded &&
        existing.cart.items.isNotEmpty &&
        (existing.cart.venueId ?? existing.barId) != event.barId) {
      return;
    }
    if (state is CheckoutSuccess) notes = '';
    CartLoaded currentState;

    if (state is CartLoaded) {
      currentState = state as CartLoaded;
    } else {
      currentState = CartLoaded(
        cart: CartModel(
          id: 0,
          userId: 0,
          items: [],
          totalItems: 0,
          subtotal: 0,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
    }

    final currentVenue = currentState.cart.venueId ?? currentState.barId;
    if (currentVenue != null && currentVenue != event.barId) {
      notes = '';
      currentState = CartLoaded(
        cart: CartModel(
          id: currentState.cart.id,
          userId: currentState.cart.userId,
          items: [],
          totalItems: 0,
          subtotal: 0,
          createdAt: currentState.cart.createdAt,
          updatedAt: DateTime.now(),
        ),
        barId: event.barId,
        version: currentState.version,
      );
    }

    final baseItems = List<CartItemModel>.from(currentState.cart.items);

    final existingIndex = baseItems.indexWhere(
      (item) => item.menuItemId == event.menuItemId,
    );

    List<CartItemModel> updatedItems;

    if (existingIndex != -1) {
      final existingItem = baseItems[existingIndex];
      final newQuantity = existingItem.quantity + event.quantity;
      updatedItems = List.from(baseItems);
      updatedItems[existingIndex] = existingItem.copyWith(
        quantity: newQuantity,
        totalPrice: newQuantity * existingItem.unitPrice,
      );
    } else {
      updatedItems = List.from(baseItems)
        ..add(
          CartItemModel(
            id: 0,
            cartId: currentState.cart.id,
            menuItemId: event.menuItemId,
            barId: event.barId,
            menuItemName: event.menuItemName,
            quantity: event.quantity,
            unitPrice: event.unitPrice,
            totalPrice: event.quantity * event.unitPrice,
          ),
        );
    }

    final updatedCart = currentState.cart.copyWith(
      items: updatedItems,
      totalItems: updatedItems.fold<int>(0, (sum, item) => sum + item.quantity),
      subtotal: updatedItems.fold<double>(
        0.0,
        (sum, item) => sum + item.totalPrice,
      ),
      total:
          updatedItems.fold<double>(0.0, (sum, item) => sum + item.totalPrice) -
          currentState.cart.discount +
          currentState.cart.tax +
          currentState.cart.tip +
          currentState.cart.deliveryFee,
    );

    final newTimestamp = DateTime.now().millisecondsSinceEpoch;
    emit(
      currentState.copyWith(
        cart: updatedCart,
        barId: event.barId,
        isLoading: true,
        lastSyncTimestamp: newTimestamp,
        version: currentState.version + 1,
      ),
    );
    add(const SyncCart());
  }

  void _onUpdateCartItem(UpdateCartItem event, Emitter<CartState> emit) {
    if (state is! CartLoaded) return;
    final currentState = state as CartLoaded;
    final currentItems = List<CartItemModel>.from(currentState.cart.items);
    final index = currentItems.indexWhere(
      (item) => item.menuItemId == event.menuItemId,
    );

    if (index != -1) {
      final item = currentItems[index];
      final updatedItem = item.copyWith(
        quantity: event.quantity,
        totalPrice: event.quantity * item.unitPrice,
      );
      currentItems[index] = updatedItem;

      final updatedCart = currentState.cart.copyWith(
        items: currentItems,
        totalItems: currentItems.fold<int>(
          0,
          (sum, item) => sum + item.quantity,
        ),
        subtotal: currentItems.fold<double>(
          0.0,
          (sum, item) => sum + item.totalPrice,
        ),
        total:
            currentItems.fold<double>(
              0.0,
              (sum, item) => sum + item.totalPrice,
            ) -
            currentState.cart.discount +
            currentState.cart.tax +
            currentState.cart.tip +
            currentState.cart.deliveryFee,
      );

      final newTimestamp = DateTime.now().millisecondsSinceEpoch;
      emit(
        currentState.copyWith(
          cart: updatedCart,
          isLoading: true,
          lastSyncTimestamp: newTimestamp,
          version: currentState.version + 1,
        ),
      );
      add(const SyncCart());
    }
  }

  void _onRemoveFromCart(RemoveFromCart event, Emitter<CartState> emit) {
    if (state is! CartLoaded) return;
    final currentState = state as CartLoaded;
    final currentItems = currentState.cart.items
        .where((item) => item.menuItemId != event.menuItemId)
        .toList();

    final updatedCart = currentState.cart.copyWith(
      items: currentItems,
      totalItems: currentItems.fold<int>(0, (sum, item) => sum + item.quantity),
      subtotal: currentItems.fold<double>(
        0.0,
        (sum, item) => sum + item.totalPrice,
      ),
      total:
          currentItems.fold<double>(0.0, (sum, item) => sum + item.totalPrice) -
          currentState.cart.discount +
          currentState.cart.tax +
          currentState.cart.tip +
          currentState.cart.deliveryFee,
    );

    final newTimestamp = DateTime.now().millisecondsSinceEpoch;
    emit(
      currentState.copyWith(
        cart: updatedCart,
        isLoading: updatedCart.items.isNotEmpty,
        lastSyncTimestamp: newTimestamp,
        version: currentState.version + 1,
      ),
    );
    add(const SyncCart());
  }

  void _onDecreaseCartItem(DecreaseCartItem event, Emitter<CartState> emit) {
    if (state is! CartLoaded) return;
    final currentState = state as CartLoaded;
    final currentItems = List<CartItemModel>.from(currentState.cart.items);
    final index = currentItems.indexWhere(
      (item) => item.menuItemId == event.menuItemId,
    );

    if (index == -1) return;

    final item = currentItems[index];
    if (item.quantity <= 1) {
      currentItems.removeAt(index);
    } else {
      currentItems[index] = item.copyWith(
        quantity: item.quantity - 1,
        totalPrice: (item.quantity - 1) * item.unitPrice,
      );
    }

    final updatedCart = currentState.cart.copyWith(
      items: currentItems,
      totalItems: currentItems.fold<int>(0, (sum, item) => sum + item.quantity),
      subtotal: currentItems.fold<double>(
        0.0,
        (sum, item) => sum + item.totalPrice,
      ),
      total:
          currentItems.fold<double>(0.0, (sum, item) => sum + item.totalPrice) -
          currentState.cart.discount +
          currentState.cart.tax +
          currentState.cart.tip +
          currentState.cart.deliveryFee,
    );

    final newTimestamp = DateTime.now().millisecondsSinceEpoch;
    emit(
      currentState.copyWith(
        cart: updatedCart,
        isLoading: updatedCart.items.isNotEmpty,
        lastSyncTimestamp: newTimestamp,
        version: currentState.version + 1,
      ),
    );
    add(const SyncCart());
  }

  void _onUpdateActivePromotions(
    UpdateActivePromotions event,
    Emitter<CartState> emit,
  ) {
    if (state is! CartLoaded) return;
    final currentState = state as CartLoaded;

    final newTimestamp = DateTime.now().millisecondsSinceEpoch;
    emit(
      currentState.copyWith(
        selectedPromotionIds: event.activePromotionIds,
        isLoading: true,
        lastSyncTimestamp: newTimestamp,
        version: currentState.version + 1,
      ),
    );
    add(const SyncCart());
  }

  Future<void> _onSyncCart(SyncCart event, Emitter<CartState> emit) async {
    final syncStartTime = DateTime.now().millisecondsSinceEpoch;
    try {
      if (state is! CartLoaded) return;
      final currentState = state as CartLoaded;

      final itemsInput = currentState.cart.items
          .map(
            (item) => CartItemInput(
              menuItemId: item.menuItemId,
              quantity: item.quantity,
            ),
          )
          .toList();

      final request = CartSyncRequest(
        items: itemsInput,
        activePromotionIds: currentState.selectedPromotionIds,
      );

      if (!event.force && _lastSyncRequest == request) {
        if (currentState.isLoading) {
          emit(currentState.copyWith(isLoading: false));
        }
        return;
      }
      _lastSyncRequest = null;
      if (event.force && !currentState.isLoading) {
        emit(currentState.copyWith(isLoading: true));
      }

      final result = await cartUsecase.syncCart(request);

      result.fold(
        (failure) {
          if (state is CartLoaded) {
            final st = state as CartLoaded;
            emit(
              st.copyWith(isLoading: false, cart: st.cart.withSyncFailure()),
            );
          }
        },
        (serverCart) {
          final latestState = state;
          if (latestState is! CartLoaded) return;

          if (latestState.lastSyncTimestamp > syncStartTime) {
            return;
          }

          _lastSyncRequest = request;
          final localItems = latestState.cart.items;
          final mergedItems = localItems.map((local) {
            final serverItem = serverCart.items.firstWhereOrNull(
              (s) => s.menuItemId == local.menuItemId,
            );
            if (serverItem != null) {
              return local.copyWith(
                id: serverItem.id, // Update temp ID with server ID
                unitPrice: serverItem.unitPrice,
                totalPrice: local.quantity * serverItem.unitPrice,
              );
            }
            return local;
          }).toList();

          final localTotal = mergedItems.fold<double>(
            0.0,
            (sum, item) => sum + item.totalPrice,
          );

          final mergedCart = latestState.cart.copyWith(
            items: mergedItems,
            discount: serverCart.discount,
            tax: serverCart.tax,
            tip: serverCart.tip,
            deliveryFee: serverCart.deliveryFee,
            total:
                localTotal -
                serverCart.discount +
                serverCart.tax +
                serverCart.tip +
                serverCart.deliveryFee,
            subtotal: localTotal,
            bundleSavings: serverCart.bundleSavings,
            subtotalAfterBundles: serverCart.subtotalAfterBundles,
            validationIssues: serverCart.validationIssues
                .where((i) => i.severity != 'sync_error')
                .toList(),
            appliedBundles: serverCart.appliedBundles,
            cashbackEarned: serverCart.cashbackEarned,
          );
          emit(latestState.copyWith(cart: mergedCart, isLoading: false));
        },
      );
    } catch (e) {
      if (state is CartLoaded) {
        emit((state as CartLoaded).copyWith(isLoading: false));
      }
    }
  }

  /// The bloc is process-wide, so it must forget the previous account's cart
  /// and pending order; this also supersedes any load still in flight.
  void _onResetCart(ResetCart event, Emitter<CartState> emit) {
    _resetGeneration++;
    pendingCheckout = null;
    notes = '';
    _lastSyncRequest = null;
    emit(const CartState.initial());
  }

  Future<CartState?> resolveFor(int barId) async {
    bool settled(CartState value) => switch (value) {
      CartLoaded(:final cart, :final isLoading) =>
        cart.items.isNotEmpty || (!isLoading && !cart.syncFailed),
      CheckoutSuccess(:final result) => result.barId == barId,
      _ => false,
    };
    bool finished(CartState value) => switch (value) {
      CartLoaded(:final cart, :final isLoading) =>
        cart.items.isNotEmpty || !isLoading,
      CheckoutSuccess() => true,
      _ => false,
    };

    try {
      for (var attempt = 0; attempt < 2 && !settled(state); attempt++) {
        final current = state;
        final next = stream.firstWhere(finished);
        final inFlight =
            current is CartLoading ||
            (current is CartLoaded && current.isLoading);
        if (!inFlight) add(LoadCart(barId: barId));
        await next.timeout(const Duration(seconds: 20));
      }
      return settled(state) ? state : null;
    } on TimeoutException {
      return null;
    } on StateError {
      return null;
    }
  }

  Future<void> _onClearCart(ClearCart event, Emitter<CartState> emit) async {
    notes = '';
    CartLoaded currentState;

    if (state is CartLoaded) {
      currentState = state as CartLoaded;
    } else {
      // Create a default CartLoaded state if we are in CheckoutSuccess or CartError
      currentState = CartLoaded(
        cart: CartModel(
          id: 0,
          userId: 0,
          items: [],
          totalItems: 0,
          subtotal: 0.0,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
    }

    final updatedCart = currentState.cart.copyWith(
      items: [],
      totalItems: 0,
      subtotal: 0.0,
      discount: 0.0,
      total: 0.0,
      bundleSavings: 0.0,
      subtotalAfterBundles: 0.0,
      validationIssues: [],
    );

    final newTimestamp = DateTime.now().millisecondsSinceEpoch;
    emit(
      currentState.copyWith(
        cart: updatedCart,
        isLoading: true,
        lastSyncTimestamp: newTimestamp,
        version: currentState.version + 1,
      ),
    );

    add(const SyncCart());
  }

  Future<void> _onCheckout(Checkout event, Emitter<CartState> emit) async {
    if (state is CartLoaded) {
      final st = state as CartLoaded;
      if (st.isLoading) {
        emit(const CartError(message: 'Please wait for cart to sync...'));
        emit(st);
        return;
      }
      if (st.cart.validationIssues.any((i) => i.severity == 'sync_error')) {
        emit(
          const CartError(
            message:
                'Cart sync failed. Please check your internet connection before checking out.',
          ),
        );
        emit(st);
        return;
      }
    }

    final currentLoadedState = state is CartLoaded ? state : null;
    emit(const CartLoading());
    final generation = _resetGeneration;
    final result = await cartUsecase.checkout(
      orderType: event.orderType,
      paymentMethod: event.paymentMethod,
      tableNumber: event.tableNumber,
      specialInstructions: event.specialInstructions,
      activePromotionIds: event.activePromotionIds,
      expectedTotal: event.expectedTotal,
    );
    // The session ended meanwhile: this answer belongs to the previous account.
    if (generation != _resetGeneration) return;
    result.fold(
      (failure) {
        final totalChanged =
            failure is ServerFailure &&
            failure.details['error_code'] == 'CART_TOTAL_CHANGED';
        emit(
          CartError(message: failure.errorMessage, totalChanged: totalChanged),
        );
        if (currentLoadedState != null) {
          emit(currentLoadedState);
        }
        if (totalChanged) {
          // Send this cart again even though it did not change here.
          _lastSyncRequest = null;
          add(const SyncCart());
        }
      },
      (checkoutResult) {
        pendingCheckout = checkoutResult;
        emit(CheckoutSuccess(result: checkoutResult));
      },
    );
  }

  Future<void> _onCheckSpotAvailability(
    CheckSpotAvailability event,
    Emitter<CartState> emit,
  ) async {
    if (state is! CartLoaded) return;
    final currentState = state as CartLoaded;

    emit(currentState.copyWith(isLoading: true));

    final result = await cartUsecase.checkSpotAvailability(
      barId: event.barId,
      spotId: event.spotId,
    );

    result.fold((failure) => emit(CartError(message: failure.errorMessage)), (
      availability,
    ) {
      emit(
        currentState.copyWith(spotAvailability: availability, isLoading: false),
      );
    });
  }
}
