import 'dart:async';

import 'package:barz/core/network/error/failures.dart';
import 'package:barz/features/bars/domain/repositories/abstract_bar_repository.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/cart/domain/usecases/cart_usecase.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockCartUsecase extends Mock implements CartUsecase {}

class MockBarRepository extends Mock implements AbstractBarRepository {}

void main() {
  setUpAll(() => registerFallbackValue(CartSyncRequest(items: const [])));

  late CartBloc cartBloc;
  late MockCartUsecase mockCartUsecase;
  late MockBarRepository mockBarRepository;

  setUp(() {
    mockCartUsecase = MockCartUsecase();
    mockBarRepository = MockBarRepository();
    cartBloc = CartBloc(
      cartUsecase: mockCartUsecase,
      barRepository: mockBarRepository,
    );
  });

  tearDown(() {
    cartBloc.close();
  });

  final tLocationConfig = LocationConfig(
    method: LocationMethod.tableNumber,
    spots: [],
  );

  final tPromotions = [
    Promotion(
      id: 'promo_1',
      name: 'Happy Hour',
      benefit: '10% off',
      type: 'discount',
      value: 10,
    ),
  ];

  final tCartModel = CartModel(
    id: 1,
    userId: 1,
    items: [],
    totalItems: 0,
    subtotal: 0,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );

  test(
    'LoadCheckoutConfig emits loaded state with config and promotions',
    () async {
      // Arrange
      // First, emit CartLoaded to simulate initial state
      // We cannot easily inject initial state, but we can emit it
      // Or we can mock the state handling?
      // CartBloc checks `if (state is CartLoaded)` in `_onLoadCheckoutConfig`
      // So we need to be in CartLoaded state.

      // Hack: We mock getCart to return tCartModel, and add LoadCart event first?
      // Or we can just test the logic if we could set state.
      // Since we can't set state directly, we'll assume we flow from LoadCart -> LoadCheckoutConfig.

      when(
        () => mockCartUsecase.getCart(),
      ).thenAnswer((_) async => Right(tCartModel));

      when(
        () => mockBarRepository.getLocationConfig(any()),
      ).thenAnswer((_) async => Right(tLocationConfig));
      when(
        () => mockBarRepository.getPromotions(any()),
      ).thenAnswer((_) async => Right(tPromotions));

      // Act
      cartBloc.add(LoadCart());
      await Future.delayed(Duration.zero); // Wait for LoadCart

      cartBloc.add(LoadCheckoutConfig(barId: 1));
      await Future.delayed(Duration.zero); // Wait for processing

      // Assert
      expect(cartBloc.state, isA<CartLoaded>());
      final state = cartBloc.state as CartLoaded;
      expect(state.locationConfig, equals(tLocationConfig));
      expect(state.activePromotions, equals(tPromotions));
    },
  );

  test('Loading the saved cart preserves items added while it loads', () async {
    final requestStarted = Completer<void>();
    final savedCart = Completer<CartModel>();
    when(
      () => mockCartUsecase.getPendingCheckout(),
    ).thenAnswer((_) async => const Right(null));
    when(() => mockCartUsecase.getCart()).thenAnswer((_) async {
      requestStarted.complete();
      return Right(await savedCart.future);
    });

    cartBloc.add(const LoadCart());
    await requestStarted.future;

    final itemAdded = cartBloc.stream.firstWhere(
      (state) => state is CartLoaded && state.cart.items.isNotEmpty,
    );
    cartBloc.add(
      const AddToCart(
        menuItemId: 3,
        barId: 7,
        menuItemName: 'Water',
        quantity: 1,
        unitPrice: 5,
      ),
    );
    await itemAdded;

    savedCart.complete(tCartModel);
    await Future<void>.delayed(Duration.zero);

    final state = cartBloc.state as CartLoaded;
    expect(state.cart.items.single.menuItemId, 3);
  });

  test(
    'Checkout config arriving mid-load does not drop the cart load',
    () async {
      final requestStarted = Completer<void>();
      final savedCart = Completer<CartModel>();
      when(
        () => mockCartUsecase.getPendingCheckout(),
      ).thenAnswer((_) async => const Right(null));
      when(() => mockCartUsecase.getCart()).thenAnswer((_) async {
        requestStarted.complete();
        return Right(await savedCart.future);
      });
      when(
        () => mockBarRepository.getLocationConfig(any()),
      ).thenAnswer((_) async => Right(tLocationConfig));
      when(
        () => mockBarRepository.getPromotions(any()),
      ).thenAnswer((_) async => Right(tPromotions));

      cartBloc.add(const LoadCart(barId: 7));
      await requestStarted.future;
      cartBloc.add(const LoadCheckoutConfig(barId: 7));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      savedCart.complete(tCartModel);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = cartBloc.state as CartLoaded;
      expect(state.isLoading, isFalse);
      expect(state.locationConfig, equals(tLocationConfig));
    },
  );

  test('ResetCart drops state and supersedes an in-flight load', () async {
    final requestStarted = Completer<void>();
    final savedCart = Completer<CartModel>();
    when(
      () => mockCartUsecase.getPendingCheckout(),
    ).thenAnswer((_) async => const Right(null));
    when(() => mockCartUsecase.getCart()).thenAnswer((_) async {
      requestStarted.complete();
      return Right(await savedCart.future);
    });

    cartBloc.add(const LoadCart());
    await requestStarted.future;
    cartBloc.add(const ResetCart());
    await Future<void>.delayed(Duration.zero);
    savedCart.complete(tCartModel);
    await Future<void>.delayed(Duration.zero);

    expect(cartBloc.state, isA<CartInitial>());
    expect(cartBloc.pendingCheckout, isNull);
  });

  test('Checkout calls usecase with correct parameters', () async {
    // Arrange
    final tCheckoutResult = CheckoutResult(
      orderId: 123,
      status: 'success',
      total: 100,
      message: 'Order created',
      paymentStatus: 'pending',
    );

    when(
      () => mockCartUsecase.checkout(
        orderType: any(named: 'orderType'),
        paymentMethod: any(named: 'paymentMethod'),
        tableNumber: any(named: 'tableNumber'),
        specialInstructions: any(named: 'specialInstructions'),
        activePromotionIds: any(named: 'activePromotionIds'),
        expectedTotal: any(named: 'expectedTotal'),
      ),
    ).thenAnswer((_) async => Right(tCheckoutResult));

    // Act
    cartBloc.add(
      Checkout(
        orderType: 'dine_in',
        paymentMethod: 'credit_card',
        tableNumber: '5',
        specialInstructions: 'No ice',
        activePromotionIds: ['promo_1'],
        expectedTotal: 100,
      ),
    );

    await Future.delayed(Duration.zero);

    // Assert
    verify(
      () => mockCartUsecase.checkout(
        orderType: 'dine_in',
        paymentMethod: 'credit_card',
        tableNumber: '5',
        specialInstructions: 'No ice',
        activePromotionIds: ['promo_1'],
        expectedTotal: 100,
      ),
    ).called(1);

    expect(cartBloc.state, isA<CheckoutSuccess>());
  });

  test('a changed total is reported and the cart is sent again', () async {
    when(
      () => mockCartUsecase.getPendingCheckout(),
    ).thenAnswer((_) async => const Right(null));
    when(
      () => mockCartUsecase.getCart(),
    ).thenAnswer((_) async => Right(tCartModel));
    when(
      () => mockCartUsecase.syncCart(any()),
    ).thenAnswer((_) async => Right(tCartModel));
    when(
      () => mockCartUsecase.checkout(
        orderType: any(named: 'orderType'),
        paymentMethod: any(named: 'paymentMethod'),
        tableNumber: any(named: 'tableNumber'),
        specialInstructions: any(named: 'specialInstructions'),
        activePromotionIds: any(named: 'activePromotionIds'),
        expectedTotal: any(named: 'expectedTotal'),
      ),
    ).thenAnswer(
      (_) async => const Left(
        ServerFailure(
          'Checkout failed',
          409,
          details: {'error_code': 'CART_TOTAL_CHANGED'},
        ),
      ),
    );
    cartBloc.add(const LoadCart());
    await cartBloc.stream.firstWhere((s) => s is CartLoaded && !s.isLoading);
    cartBloc.add(const SyncCart());
    await Future<void>.delayed(const Duration(milliseconds: 600));

    final error = cartBloc.stream.firstWhere((s) => s is CartError);
    cartBloc.add(
      const Checkout(
        orderType: 'dine_in',
        paymentMethod: 'pix',
        expectedTotal: 91.8,
      ),
    );
    expect((await error as CartError).totalChanged, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 600));

    expect(cartBloc.state, isA<CartLoaded>());
    verify(() => mockCartUsecase.syncCart(any())).called(2);
  });

  for (final outcome in <String, Either<Failure, CheckoutResult>>{
    'changed total': const Left(
      ServerFailure(
        'Checkout failed',
        409,
        details: {'error_code': 'CART_TOTAL_CHANGED'},
      ),
    ),
    'success': Right(
      CheckoutResult(
        orderId: 123,
        status: 'success',
        total: 100,
        message: 'Order created',
        paymentStatus: 'pending',
      ),
    ),
  }.entries) {
    test('a checkout ${outcome.key} after ResetCart is discarded', () async {
      final requestStarted = Completer<void>();
      final answer = Completer<Either<Failure, CheckoutResult>>();
      when(
        () => mockCartUsecase.getPendingCheckout(),
      ).thenAnswer((_) async => const Right(null));
      when(
        () => mockCartUsecase.getCart(),
      ).thenAnswer((_) async => Right(tCartModel));
      when(
        () => mockCartUsecase.syncCart(any()),
      ).thenAnswer((_) async => Right(tCartModel));
      when(
        () => mockCartUsecase.checkout(
          orderType: any(named: 'orderType'),
          paymentMethod: any(named: 'paymentMethod'),
          tableNumber: any(named: 'tableNumber'),
          specialInstructions: any(named: 'specialInstructions'),
          activePromotionIds: any(named: 'activePromotionIds'),
          expectedTotal: any(named: 'expectedTotal'),
        ),
      ).thenAnswer((_) {
        requestStarted.complete();
        return answer.future;
      });
      cartBloc.add(const LoadCart());
      await cartBloc.stream.firstWhere((s) => s is CartLoaded && !s.isLoading);

      cartBloc.add(
        const Checkout(
          orderType: 'dine_in',
          paymentMethod: 'pix',
          expectedTotal: 91.8,
        ),
      );
      await requestStarted.future;
      cartBloc.add(const ResetCart());
      await cartBloc.stream.firstWhere((s) => s is CartInitial);
      answer.complete(outcome.value);
      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(cartBloc.state, isA<CartInitial>());
      expect(cartBloc.pendingCheckout, isNull);
      verifyNever(() => mockCartUsecase.syncCart(any()));
    });
  }

  group('venue', () {
    CartModel savedAt(int barId) => tCartModel.copyWith(
      items: [
        CartItemModel(
          id: 1,
          cartId: 1,
          menuItemId: 1,
          barId: barId,
          menuItemName: 'Chopp',
          quantity: 2,
          unitPrice: 10,
          totalPrice: 20,
        ),
      ],
      subtotal: 20,
      discount: 5,
      total: 15,
    );

    Future<CartLoaded> settled() async =>
        await cartBloc.stream.firstWhere((s) => s is CartLoaded && !s.isLoading)
            as CartLoaded;

    setUp(() {
      when(
        () => mockCartUsecase.getPendingCheckout(),
      ).thenAnswer((_) async => const Right(null));
      when(
        () => mockCartUsecase.getCart(),
      ).thenAnswer((_) async => Right(savedAt(7)));
    });

    test('opening the cart elsewhere keeps the venue of its items', () async {
      cartBloc.add(const LoadCart(barId: 9));
      expect((await settled()).barId, 7);
      cartBloc.add(const LoadCart(barId: 9));
      await Future<void>.delayed(Duration.zero);
      expect((cartBloc.state as CartLoaded).barId, 7);
    });

    test(
      'switching venue drops items, discount, promotions and notes',
      () async {
        when(
          () => mockCartUsecase.syncCart(any()),
        ).thenAnswer((_) async => Right(savedAt(7)));
        cartBloc.add(const LoadCart());
        await settled();
        cartBloc
          ..notes = 'sem gelo'
          ..add(const UpdateActivePromotions(activePromotionIds: ['1']))
          ..add(
            const AddToCart(
              menuItemId: 3,
              barId: 9,
              menuItemName: 'Gin',
              quantity: 1,
              unitPrice: 30,
            ),
          );
        await Future<void>.delayed(Duration.zero);
        final state = cartBloc.state as CartLoaded;
        expect(state.barId, 9);
        expect(state.cart.items.single.menuItemId, 3);
        expect(state.cart.total, 30);
        expect(state.selectedPromotionIds, isEmpty);
        expect(cartBloc.notes, isEmpty);
      },
    );

    test('a failed load is reported and resolveFor retries it', () async {
      when(
        () => mockCartUsecase.getCart(),
      ).thenAnswer((_) async => const Left(ServerFailure('down', 500)));
      cartBloc.add(const LoadCart());
      expect((await settled()).cart.syncFailed, isTrue);

      when(
        () => mockCartUsecase.getCart(),
      ).thenAnswer((_) async => Right(savedAt(7)));
      final resolved = await cartBloc.resolveFor(9) as CartLoaded;
      expect(resolved.cart.venueId, 7);
    });

    test(
      'resolveFor looks behind an unpaid order from another venue',
      () async {
        when(() => mockCartUsecase.getPendingCheckout()).thenAnswer(
          (_) async => Right(
            CheckoutResult(
              orderId: 1,
              barId: 7,
              status: 'pending',
              paymentStatus: 'pending',
              total: 10,
              message: '',
            ),
          ),
        );
        cartBloc.add(const LoadCart());
        await cartBloc.stream.firstWhere((s) => s is CheckoutSuccess);
        expect(await cartBloc.resolveFor(9), isA<CartLoaded>());
      },
    );

    test('undoing an edit never leaves the cart updating', () async {
      when(
        () => mockCartUsecase.syncCart(any()),
      ).thenAnswer((_) async => Right(savedAt(7)));
      cartBloc.add(const LoadCart());
      await settled();
      cartBloc.add(const SyncCart(force: true));
      await settled();
      cartBloc
        ..add(const UpdateCartItem(menuItemId: 1, quantity: 3))
        ..add(const UpdateCartItem(menuItemId: 1, quantity: 2));
      await Future<void>.delayed(Duration.zero);
      expect((cartBloc.state as CartLoaded).isLoading, isTrue);
      await settled();
      verify(() => mockCartUsecase.syncCart(any())).called(1);
    });
  });
}
