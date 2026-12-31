import 'package:barz/features/payments/domain/models/billing_address.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/checkin_gate.dart';
import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart'
    as cart_event;
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/payments/domain/models/checkout_models.dart';
import 'package:barz/features/payments/domain/models/payment_method.dart';
import 'package:barz/features/payments/domain/usecases/payment_usecase.dart';
import 'package:barz/features/payments/presentation/bloc/payment_bloc.dart';
import 'package:barz/features/payments/presentation/bloc/payment_event.dart';
import 'package:barz/features/payments/presentation/bloc/payment_state.dart';
import 'package:barz/features/payments/presentation/widgets/pix_payment_modal.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/features/user/presentation/bloc/user_bloc.dart';
import 'package:barz/features/user/presentation/bloc/user_event.dart';
import 'package:barz/features/payments/domain/models/payment_model.dart';
import 'package:barz/core/utils/idempotency.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/payments/domain/services/card_tokenizer.dart';
import 'package:barz/features/payments/data/services/mercadopago_card_tokenizer.dart';
import 'package:barz/features/venue_payments/domain/checkout_payment_config.dart';
import 'package:barz/features/user/domain/models/user_document.dart';
import 'package:barz/features/user/domain/models/user_model.dart';
import 'package:barz/features/user/presentation/bloc/user_state.dart';

import 'dart:async';
import 'dart:convert';
import '../widgets/checkout_location_sheet.dart';
import '../widgets/save_card_consent_sheet.dart';
import '../widgets/saved_card_cvv_sheet.dart';
import '../widgets/checkout_order_summary.dart';
import '../widgets/pay_button.dart';
import '../widgets/payment_methods_card.dart';
import '../widgets/payment_options_grid.dart';
import 'package:barz/core/theme/theme_cubit.dart';
import '../widgets/security_indicators.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:barz/core/design/tokens/dobar_colors.dart';
import 'package:barz/core/router/route_arguments.dart';

class CheckoutArguments {
  final List<CartItem> items;
  final double subtotal;
  final double total;
  final double bundleSavings;
  final Coupon? coupon;
  final String? instructions;
  final List<String>? activePromotionIds;
  final CheckoutResult? pendingResult;

  CheckoutArguments({
    required this.items,
    required this.subtotal,
    required this.total,
    required this.bundleSavings,
    this.coupon,
    this.instructions,
    this.activePromotionIds,
    this.pendingResult,
  });
}

class CheckoutPage extends StatefulWidget {
  final CheckoutArguments? arguments;

  const CheckoutPage({super.key, this.arguments});

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  String? _selectedCardId;
  bool _isProcessing = false;
  bool _isWaitingForProfile = false;
  bool _isOpeningRegistration = false;
  bool _isWaitingForDocument = false;
  int? _cachedBarId;
  CheckoutResult? _checkoutResult;
  String? _paymentAttemptKey;
  // Debug test-card token, kept with _paymentAttemptKey: the backend fingerprints
  // the token, so a retry of the same attempt must reuse it.
  String? _debugCardToken;
  bool _pixModalOpen = false;
  String? _pollingPaymentId;
  bool _resumePaymentAfterDocument = true;
  Timer? _pixPollTimer;
  int _pixPollCount = 0;
  PixPaymentResponse? _currentPixPayment;
  int? _currentPixOrderId;

  static const _pollInterval = Duration(seconds: 3);
  static const _quickPolls = 30;

  /// Checks that may fail in a row before the page stops waiting.
  static const _maxFailedChecks = 10;

  /// How this venue takes payments (spec M01). Pagar.me until it loads.
  CheckoutPaymentConfig _paymentConfig = CheckoutPaymentConfig.pagarme;
  int? _paymentConfigBarId;

  /// True when the last config request failed: the venue's provider is then
  /// unknown, so card payments wait for a successful retry.
  bool _paymentConfigFailed = false;

  /// One-use Mercado Pago token for the card typed in this checkout.
  MercadoPagoCardToken? _mpCard;
  static const _mpCardId = '__mp_card__';
  String _mpExpiry = '';

  /// Cards saved from this checkout, shown without reloading the list: a reload
  /// goes through [PaymentBloc] and could disturb a charge in progress.
  final List<PaymentMethod> _savedHere = [];

  /// Id of the saved copy of [_mpCard], hidden while the typed card is listed.
  String? _typedCardSavedId;

  /// One-use token for a saved card plus the CVV typed now, and the card it is for.
  MercadoPagoCardToken? _savedCardToken;
  String? _savedCardTokenFor;

  /// What the customer chose when they tapped Pay. The charge uses this, not
  /// the live selection, because the order is created after several awaits
  /// (check-in, location, checkout) and a Mercado Pago venue rejects a card
  /// charge without its token. Null when this page has not asked to pay.
  _ChargeSelection? _charge;

  @override
  void initState() {
    super.initState();
    _checkoutResult = widget.arguments?.pendingResult;
    _cachedBarId = _checkoutResult?.barId;
    _paymentAttemptKey = _checkoutResult?.paymentAttemptKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<UserBloc>().add(const UserEvent.loadCurrentUser());
        _loadPaymentConfig();
      }
    });
  }

  int? _venueId() {
    final cartState = context.read<CartBloc>().state;
    return _checkoutResult?.barId ??
        (cartState is CheckoutSuccess
            ? cartState.result.barId
            : cartState is CartLoaded
            ? cartState.barId
            : _cachedBarId);
  }

  Future<void> _loadPaymentConfig() async {
    final barId = _venueId();
    if (barId == null ||
        barId == _paymentConfigBarId ||
        !getItInjector.isRegistered<CheckoutPaymentConfigRepository>()) {
      return;
    }
    _paymentConfigBarId = barId;
    try {
      final config = await getItInjector<CheckoutPaymentConfigRepository>()
          .load(barId);
      if (!mounted) return;
      setState(() {
        _paymentConfig = config;
        _paymentConfigFailed = false;
        if (config.isMercadoPago && _selectedCardId != null) {
          final id = _selectedCardId!;
          // Saved Pagar.me cards can't be charged by a Mercado Pago venue.
          if (!id.startsWith('__') && _venueSavedCard(id) == null) {
            _selectedCardId = null;
          }
        }
        if (!config.isMercadoPago && _selectedCardId != null) {
          final id = _selectedCardId!;
          // Saved Mercado Pago cards can't be charged through Pagar.me.
          final selected = context
              .read<PaymentBloc>()
              .state
              .savedCards
              .where((c) => c.id?.toString() == id)
              .firstOrNull;
          if (selected?.isMercadoPago ?? false) _selectedCardId = null;
        }
      });
    } catch (_) {
      // Provider unknown: block card submission until a retry succeeds.
      _paymentConfigBarId = null;
      if (mounted) setState(() => _paymentConfigFailed = true);
    }
  }

  /// Tokenizes with the venue's own Mercado Pago account (Split 1:1).
  Future<Map<String, String>> _tokenizeWithMercadoPago(CardDetails card) async {
    final publicKey = _paymentConfig.publicKey;
    final user = context.read<UserBloc>().state.user;
    final cpf = user?.documents
        .where((d) => d.type == DocumentType.cpf && d.number.trim().isNotEmpty)
        .firstOrNull;
    if (publicKey == null || !_paymentConfig.available) {
      throw const CardTokenizationException(unavailable: true);
    }
    if (cpf == null) throw const CardTokenizationException();
    final token = await getItInjector<MercadoPagoCardTokenizer>().tokenize(
      publicKey: publicKey,
      card: card,
      documentNumber: cpf.number,
    );
    String? saveToken;
    if (_paymentConfig.savedCards && mounted && await _askToSaveCard()) {
      // A token is single-use, so saving needs its own.
      saveToken = (await getItInjector<MercadoPagoCardTokenizer>().tokenize(
        publicKey: publicKey,
        card: card,
        documentNumber: cpf.number,
      )).token;
    }
    // Commit only once every token exists, so a failure keeps the prior card.
    _mpCard = token;
    _typedCardSavedId = null;
    if (saveToken != null && mounted) unawaited(_saveCard(saveToken, token));
    return {'token': token.token, 'provider_method_id': token.paymentMethodId};
  }

  Future<bool> _askToSaveCard() => SaveCardConsentSheet.show(context);

  /// A card saved at this venue, by the id used in the card list.
  PaymentMethod? _venueSavedCard(String id) {
    return _venueSavedCards(
      context.read<PaymentBloc>().state,
    ).where((c) => c.id?.toString() == id).firstOrNull;
  }

  /// Usable Mercado Pago cards saved at this venue, including the ones saved
  /// from this checkout.
  List<PaymentMethod> _venueSavedCards(PaymentState state) {
    final venue = _venueId();
    final loadedIds = state.savedCards.map((c) => c.id).toSet();
    return [
      ...state.savedCards,
      ..._savedHere.where((c) => !loadedIds.contains(c.id)),
    ].where((c) => c.isMercadoPago && c.barId == venue && c.isUsable).toList();
  }

  void _clearMercadoPagoCard() {
    _typedCardSavedId = null;
    _savedCardToken = null;
    _savedCardTokenFor = null;
    if (_mpCard == null) return;
    _mpCard = null;
    if (_selectedCardId == _mpCardId) _selectedCardId = null;
  }

  /// Asks for the CVV of the selected saved card and builds its payment token.
  /// False when the customer backs out or the token cannot be made.
  Future<bool> _ensureSavedCardToken() async {
    final id = _selectedCardId;
    final saved = id == null ? null : _venueSavedCard(id);
    if (saved == null || !_paymentConfig.isMercadoPago) return true;
    if (_savedCardToken != null && _savedCardTokenFor == id) return true;
    final publicKey = _paymentConfig.publicKey;
    final l10n = AppLocalizations.of(context)!;
    final cvv = await SavedCardCvvSheet.show(
      context,
      cardLabel: saved.displayName,
    );
    if (cvv == null || !mounted) return false;
    try {
      final token = await getItInjector<MercadoPagoCardTokenizer>()
          .tokenizeSavedCard(
            publicKey: publicKey ?? '',
            cardId: saved.providerCardId ?? '',
            cvv: cvv,
            paymentMethodId: saved.brand ?? '',
            lastFour: saved.lastFourDigits ?? '',
            issuerId: saved.issuerId,
          );
      if (!mounted) return false;
      if (_selectedCardId != id) {
        // The customer picked another card while tokenizing.
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.payment_card_token_failed)));
        return false;
      }
      _savedCardToken = token;
      _savedCardTokenFor = id;
      return true;
    } on CardTokenizationException {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.payment_card_token_failed)));
      }
      return false;
    }
  }

  /// Saves the typed card as soon as the customer agrees, whether or not the
  /// payment goes through later. A failure is reported and never blocks paying.
  Future<void> _saveCard(String saveToken, MercadoPagoCardToken typed) async {
    final barId = _venueId();
    if (barId == null) return;
    // Root messenger: checkout may close before the save finishes.
    final messenger = ScaffoldMessenger.of(context);
    final result = await getItInjector<PaymentUsecase>().addMercadoPagoCard(
      barId: barId,
      cardToken: saveToken,
      consentVersion: cardConsentVersion,
    );
    result.fold(
      (failure) {
        if (messenger.mounted) {
          messenger.showSnackBar(SnackBar(content: Text(failure.errorMessage)));
        }
      },
      (card) {
        if (!mounted) return;
        setState(() {
          _savedHere
            ..removeWhere((c) => c.id == card.id)
            ..add(card);
          if (identical(_mpCard, typed)) {
            _typedCardSavedId = card.id?.toString();
          }
        });
      },
    );
  }

  CardBrand _mercadoPagoBrand(String methodId) => switch (methodId) {
    'master' || 'debmaster' => CardBrand.mastercard,
    'elo' || 'debelo' => CardBrand.elo,
    'amex' => CardBrand.amex,
    _ => CardBrand.visa,
  };

  /// Use the sandbox test card only when explicitly requested without a saved card.
  bool get _debugTestCardActive => _debugTestCardFor(_selectedCardId);

  bool _debugTestCardFor(String? selectedId) =>
      kDebugMode &&
      const bool.fromEnvironment('PAGARME_DEBUG_TEST_CARD') &&
      const String.fromEnvironment(
        'PAGARME_PUBLIC_KEY',
      ).startsWith('pk_test_') &&
      selectedId == null;

  /// Freezes the chosen payment method, with its Mercado Pago token when the
  /// venue uses Mercado Pago. Null when a Mercado Pago card has no token.
  _ChargeSelection? _captureCharge() {
    final id = _selectedCardId;
    final mercadoPago = _paymentConfig.isMercadoPago;
    if (!mercadoPago || id == '__pix__') {
      return _ChargeSelection(selectedId: id, mercadoPago: mercadoPago);
    }
    final card = id == _mpCardId
        ? _mpCard
        : (id != null && _savedCardTokenFor == id ? _savedCardToken : null);
    if (card == null) return null;
    return _ChargeSelection(selectedId: id, mercadoPago: true, card: card);
  }

  /// Captures the charge or tells the customer to pick a payment method.
  bool _prepareCharge(BuildContext context) {
    final charge = _captureCharge();
    if (charge == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.payment_select_method),
        ),
      );
      return false;
    }
    _charge = charge;
    return true;
  }

  /// Pagar.me approved test card (docs: checkout order skill, "Dados de teste").
  /// Tokenized provider-side with the public key, like a real card.
  Future<String?> _debugTestCardToken() async {
    try {
      final now = DateTime.now();
      final token = await getItInjector<CardTokenizer>().tokenize(
        number: '4000000000000010',
        holderName: 'Dobar Debug',
        expMonth: 12,
        expYear: now.year + 2,
        cvv: '123',
      );
      debugPrint('[checkout] debug test card tokenized (4000...0010)');
      return token;
    } on CardTokenizationException catch (e) {
      debugPrint(
        '[checkout] debug test card tokenization failed '
        '(unavailable=${e.unavailable}); is PAGARME_PUBLIC_KEY=pk_... '
        'passed via --dart-define?',
      );
      return null;
    }
  }

  void _debugLogPayload(PaymentRequest request) {
    if (!kDebugMode) return;
    final json = request.toJson();
    final method = Map<String, dynamic>.from(json['payment_method'] as Map);
    if (method['token'] is String) method['token'] = 'token_<redacted>';
    json['payment_method'] = method;
    final customer = json['customer_info'];
    if (customer is Map) {
      final doc = (customer['document'] ?? '').toString();
      final phone = customer['phone']?.toString();
      json['customer_info'] = {
        'name': '<redacted>',
        'email': '<redacted>',
        // Digits replaced, punctuation and length kept: enough to spot a
        // malformed number without exposing it.
        if (phone != null) 'phone': phone.replaceAll(RegExp(r'\d'), '9'),
        'document': doc.length > 2
            ? '${'*' * (doc.length - 2)}${doc.substring(doc.length - 2)}'
            : doc,
      };
    }
    debugPrint(
      '[checkout] POST payments/v2/charge '
      'X-Idempotency-Key=${request.idempotencyKey}\n'
      '${const JsonEncoder.withIndent('  ').convert(json)}',
    );
  }

  Future<bool> _beforeAddCard() async {
    final user = context.read<UserBloc>().state.user;
    if (user == null) {
      context.read<UserBloc>().add(const UserEvent.loadCurrentUser());
      return false;
    }
    if (!user.hasCompletedRegistration) {
      await _openCompleteRegistration(user);
      return false;
    }
    if (!user.documents.any(
      (doc) => doc.type == DocumentType.cpf && doc.number.trim().isNotEmpty,
    )) {
      _resumePaymentAfterDocument = false;
      _showCpfPrompt(context, user);
      return false;
    }
    return true;
  }

  SavedCard _fromPaymentMethod(PaymentMethod m) {
    CardBrand brand = CardBrand.visa;
    final rawBrand = (m.brand ?? '').toLowerCase();
    if (rawBrand.contains('master')) brand = CardBrand.mastercard;
    if (rawBrand.contains('elo')) brand = CardBrand.elo;
    if (rawBrand.contains('amex')) brand = CardBrand.amex;

    final expMonth = m.expiryMonth ?? 0;
    final expYear = m.expiryYear ?? 0;

    final monthStr = expMonth.toString().padLeft(2, '0');
    final yearFullStr = expYear.toString().padLeft(2, '0');
    final yearStr = yearFullStr.length >= 2
        ? yearFullStr.substring(yearFullStr.length - 2)
        : yearFullStr;

    final expiry = '$monthStr/$yearStr';

    return SavedCard(
      id: m.id?.toString() ?? '',
      brand: brand,
      last4: m.lastFourDigits ?? '',
      expiry: expiry,
    );
  }

  void _onAddCardComplete(Map<String, String> cardData) {
    if (_paymentConfig.isMercadoPago) {
      if (_mpCard == null || cardData['token'] != _mpCard!.token) return;
      setState(() {
        _selectedCardId = _mpCardId;
        _mpExpiry = cardData['expiry'] ?? '';
        // A new token is a new charge: don't reuse a key tied to another card.
        final orderId = _checkoutResult?.orderId;
        if (orderId != null) {
          _paymentAttemptKey = IdempotencyKey.forPayment(orderId);
          _checkoutResult?.paymentAttemptKey = _paymentAttemptKey;
        }
      });
      return;
    }
    final brand = cardData['brand'] ?? 'visa';
    final lastFour = cardData['last4'] ?? '';
    final expParts = (cardData['expiry'] ?? '').split('/');
    final expMonth = int.tryParse(expParts.isNotEmpty ? expParts[0] : '') ?? 0;
    final expYear = int.tryParse(expParts.length > 1 ? expParts[1] : '') ?? 0;
    final token = cardData['token'];
    if (token == null || !token.startsWith('token_')) return;
    final billingAddress = BillingAddress.fromFlatMap(cardData);
    if (billingAddress == null) return;

    context.read<PaymentBloc>().add(
      AddSavedCard(
        cardToken: token,
        lastFour: lastFour,
        brand: brand,
        expMonth: expMonth,
        expYear: expYear.toString().length == 2 ? 2000 + expYear : expYear,
        isDefault: false,
        billingAddress: billingAddress,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    if (widget.arguments == null) {
      return Scaffold(body: Center(child: Text(l10n.error_generic)));
    }

    final args = widget.arguments!;
    final isDark = theme.brightness == Brightness.dark;

    final orderItems = args.items
        .map(
          (item) => OrderItem(
            name: item.name,
            quantity: item.quantity,
            price: item.price,
          ),
        )
        .toList();

    OrderDiscount? orderDiscount;
    if (args.coupon != null) {
      orderDiscount = OrderDiscount(
        amount: args.coupon!.discount,
        code: args.coupon!.code,
      );
    } else if (args.bundleSavings > 0) {
      orderDiscount = OrderDiscount(
        amount: args.bundleSavings,
        code: 'BUNDLES',
      );
    }

    final userState = context.read<UserBloc>().state;
    final isPro = userState.user?.isPro ?? false;
    final cashback = args.total * (isPro ? 0.10 : 0.05);

    return MultiBlocListener(
      listeners: [
        BlocListener<CartBloc, CartState>(listener: _listenToCartState),
        BlocListener<PaymentBloc, PaymentState>(
          listener: _listenToPaymentState,
        ),
        BlocListener<UserBloc, UserState>(
          listener: (context, state) {
            if (_isWaitingForProfile &&
                !state.isLoading &&
                state.error == null &&
                state.user != null) {
              setState(() => _isWaitingForProfile = false);
              if (state.user!.hasCompletedRegistration) {
                _handlePayment(context, widget.arguments!);
              } else {
                _openCompleteRegistration(state.user!);
              }
            } else if (_isWaitingForDocument && state.user != null) {
              final user = state.user!;
              final hasCpf = user.documents.any(
                (d) => d.type == DocumentType.cpf,
              );
              if (hasCpf && !state.isUpdating) {
                setState(() => _isWaitingForDocument = false);
                if (_resumePaymentAfterDocument) {
                  _handlePayment(context, widget.arguments!);
                }
              }
            }
            if (state.error != null &&
                !state.isLoading &&
                !state.isUpdating &&
                (_isWaitingForDocument || _isWaitingForProfile)) {
              setState(() {
                _isWaitingForDocument = false;
                _isWaitingForProfile = false;
              });
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(state.error!)));
            }
          },
        ),
      ],
      child: Scaffold(
        backgroundColor: isDark ? barzDark : Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              _buildHeader(context, l10n, isDark),
              Expanded(
                child: BlocBuilder<PaymentBloc, PaymentState>(
                  builder: (context, paymentState) {
                    final isMercadoPago = _paymentConfig.isMercadoPago;
                    final mpCard = _mpCard;
                    final venueCards = isMercadoPago
                        ? _venueSavedCards(paymentState).where(
                            (c) =>
                                mpCard == null ||
                                c.id?.toString() != _typedCardSavedId,
                          )
                        : const <PaymentMethod>[];
                    final savedCards = isMercadoPago
                        ? [
                            ...venueCards.map(_fromPaymentMethod),
                            if (mpCard != null)
                              SavedCard(
                                id: _mpCardId,
                                brand: _mercadoPagoBrand(
                                  mpCard.paymentMethodId,
                                ),
                                last4: mpCard.lastFour,
                                expiry: _mpExpiry,
                              ),
                          ]
                        : paymentState.savedCards
                              .where(
                                (card) => card.isUsable && !card.isMercadoPago,
                              )
                              .map(_fromPaymentMethod)
                              .toList();

                    if (_selectedCardId == null && savedCards.isNotEmpty) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          setState(() => _selectedCardId = savedCards.first.id);
                        }
                      });
                    }

                    return SingleChildScrollView(
                      padding: const EdgeInsets.only(bottom: 120),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 24),
                          CheckoutOrderSummary(
                                items: orderItems,
                                subtotal: args.subtotal,
                                discount: orderDiscount,
                                cashback: cashback,
                                total: args.total,
                                isPro: isPro,
                              )
                              .animate()
                              .fadeIn(duration: 600.ms)
                              .slideY(begin: 0.1, end: 0),

                          const SizedBox(height: 32),

                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              l10n.payment_methods_title,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : Colors.black,
                              ),
                            ),
                          ),

                          const SizedBox(height: 16),

                          PaymentMethodsCard(
                            savedCards: savedCards,
                            selectedCardId: _selectedCardId,
                            onSelectCard: (id) =>
                                setState(() => _selectedCardId = id),
                            onAddCardComplete: _onAddCardComplete,
                            beforeAddCard: _beforeAddCard,
                            tokenizeCard: isMercadoPago
                                ? _tokenizeWithMercadoPago
                                : null,
                            collectBillingAddress: !isMercadoPago,
                            notice: isMercadoPago && !_paymentConfig.available
                                ? l10n.payment_venue_unavailable
                                : null,
                            paymentOptions: [
                              PaymentOptionItem(
                                label: l10n.payment_method_pix,
                                icon: LucideIcons.qr_code,
                                iconColor: const Color(0xFF32BCAD),
                                onTap: () =>
                                    setState(() => _selectedCardId = '__pix__'),
                              ),
                            ],
                            onApplePay: () =>
                                setState(() => _selectedCardId = '__apple__'),
                            onGooglePay: () =>
                                setState(() => _selectedCardId = '__google__'),
                            isDark: isDark,
                            isLoadingCards:
                                !isMercadoPago && paymentState.isLoading,
                          ).animate().fadeIn(delay: 200.ms),

                          const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 24,
                            ),
                            child: SecurityIndicators(),
                          ),
                          if (isMercadoPago)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                              child: Text(
                                l10n.payment_card_not_saved_notice,
                                key: const ValueKey('payment-legal-notice'),
                                textAlign: TextAlign.center,
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 11,
                                  height: 1.4,
                                  color: context.dobarColors.labelSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        bottomSheet: Container(
          padding: EdgeInsets.fromLTRB(
            24,
            20,
            24,
            MediaQuery.of(context).padding.bottom + 20,
          ),
          decoration: BoxDecoration(
            color: isDark ? context.dobarColors.background : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 20,
                offset: const Offset(0, -5),
              ),
            ],
          ),
          child: PayButton(
            total: widget.arguments?.total ?? 0,
            isLoading:
                _isProcessing || _isWaitingForProfile || _isOpeningRegistration,
            loadingLabel: _isWaitingForProfile
                ? l10n.payment_loading_profile
                : null,
            onPressed: () => _handlePayment(context, widget.arguments!),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AppLocalizations l10n,
    bool isDark,
  ) {
    final colors = context.dobarColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      child: Row(
        children: [
          _CircleIconButton(
            onPressed: () => context.pop(),
            icon: LucideIcons.chevron_left,
            isDark: isDark,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.payment_title,
                  style: GoogleFonts.spaceGrotesk(
                    color: isDark ? Colors.white : Colors.black,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  l10n.checkout_order_details,
                  style: GoogleFonts.spaceGrotesk(
                    color: colors.labelSecondary,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
          _CircleIconButton(
            onPressed: () => context.read<ThemeCubit>().toggleTheme(),
            icon: isDark ? LucideIcons.sun : LucideIcons.moon,
            isDark: isDark,
            iconColor: isDark ? colors.buttonPrimary : null,
          ),
        ],
      ),
    );
  }

  Future<void> _handlePayment(
    BuildContext context,
    CheckoutArguments args,
  ) async {
    if (_isProcessing || _isWaitingForProfile || _isOpeningRegistration) {
      return;
    }

    final userState = context.read<UserBloc>().state;
    if (userState.user == null) {
      setState(() => _isWaitingForProfile = true);
      context.read<UserBloc>().add(const UserEvent.loadCurrentUser());
      return;
    }

    if (!userState.user!.hasCompletedRegistration) {
      _openCompleteRegistration(userState.user!);
      return;
    }

    if (_paymentConfigFailed && _selectedCardId != '__pix__') {
      // Retry on every tap; the card flow depends on which provider the venue uses.
      _loadPaymentConfig();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.payment_venue_unavailable,
          ),
        ),
      );
      return;
    }

    if (_paymentConfig.isMercadoPago && !_paymentConfig.available) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.payment_venue_unavailable,
          ),
        ),
      );
      return;
    }

    final mpCardReady =
        (_selectedCardId == _mpCardId && _mpCard != null) ||
        (_selectedCardId != null && _venueSavedCard(_selectedCardId!) != null);
    if (_selectedCardId != '__pix__' &&
        !mpCardReady &&
        (_paymentConfig.isMercadoPago ||
            int.tryParse(_selectedCardId ?? '') == null) &&
        !_debugTestCardActive) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.payment_select_method),
        ),
      );
      return;
    }
    if (!userState.user!.documents.any(
      (doc) => doc.type == DocumentType.cpf && doc.number.trim().isNotEmpty,
    )) {
      _resumePaymentAfterDocument = true;
      _showCpfPrompt(context, userState.user!);
      return;
    }
    final cartState = context.read<CartBloc>().state;
    final venue = _venueId();
    if (venue == null ||
        !await CheckinGate.ensure(context, venue) ||
        !context.mounted) {
      return;
    }
    if (!await _ensureSavedCardToken() || !context.mounted) return;
    if (_checkoutResult != null) {
      if (!_prepareCharge(context)) return;
      _initiatePaymentProcess(context, _checkoutResult!);
      return;
    }
    if (cartState is CheckoutSuccess) {
      // If we already have a successful checkout, just re-trigger payment process
      // (e.g. after adding a document)
      if (!_prepareCharge(context)) return;
      _initiatePaymentProcess(context, cartState.result);
      return;
    }

    // The cart may have loaded its location config while the gates above were
    // pending, so read it again; without it a spot-list venue would get a
    // free-text field the backend rejects.
    final cartBloc = context.read<CartBloc>();
    var locationConfig = cartBloc.state is CartLoaded
        ? (cartBloc.state as CartLoaded).locationConfig
        : null;
    if (locationConfig == null && cartBloc.state is CartLoaded) {
      cartBloc.add(cart_event.LoadCheckoutConfig(barId: venue));
      try {
        final loaded = await cartBloc.stream
            .firstWhere((s) => s is CartLoaded && s.locationConfig != null)
            .timeout(const Duration(seconds: 8));
        locationConfig = (loaded as CartLoaded).locationConfig;
      } catch (_) {
        locationConfig = null;
      }
      if (!context.mounted) return;
    }
    if (locationConfig == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.checkout_location_unavailable,
          ),
        ),
      );
      return;
    }

    // The backend binds the order to the check-in location, so confirm (or
    // collect) it here and save it to the check-in before creating the order.
    final location = await CheckoutLocationSheet.show(
      context,
      current: getItInjector<CheckinBloc>().state.activeCheckin?.tableNumber,
      config: locationConfig,
    );
    if (location == null || !context.mounted) return;
    if (!_prepareCharge(context)) return;

    setState(() => _isProcessing = true);

    if (cartState is CartLoaded) {
      _cachedBarId = cartState.barId;
    }

    context.read<CartBloc>().add(
      cart_event.Checkout(
        orderType: 'dine_in',
        paymentMethod: _charge?.selectedId == '__pix__' ? 'pix' : 'credit_card',
        tableNumber: location,
        specialInstructions: args.instructions,
        activePromotionIds: args.activePromotionIds,
        expectedTotal: args.total,
      ),
    );
  }

  Future<void> _openCompleteRegistration(UserModel user) async {
    if (_isOpeningRegistration || !mounted) return;
    setState(() => _isOpeningRegistration = true);
    final completed = await context.push<bool>(
      AppRoute.completeRegistration.path,
      extra: CompleteRegistrationArguments(
        prefilledEmail: user.email,
        prefilledName: user.displayName,
        prefilledPhone: user.phoneNumber,
        termsAccepted: user.termsAccepted,
        privacyAccepted: user.privacyAccepted,
        returnToCheckout: true,
      ),
    );
    if (!mounted) return;
    setState(() => _isOpeningRegistration = false);
    if (completed == true) {
      context.read<UserBloc>().add(const UserEvent.loadCurrentUser());
    }
  }

  void _initiatePaymentProcess(BuildContext context, CheckoutResult result) {
    // One Pay tap, one charge: a later checkout event needs a new tap.
    final charge = _charge;
    _charge = null;
    _checkoutResult = result;
    _cachedBarId = result.barId ?? _cachedBarId;
    if (const {
      'paid',
      'completed',
      'approved',
    }.contains(result.paymentStatus)) {
      if (mounted) setState(() => _isProcessing = false);
      context.read<CartBloc>().add(cart_event.ClearCart());
      AppRoute.goOrder(context, result.orderId);
      return;
    }

    // Never charge more than the total on screen, give or take a rounded cent.
    if (result.total > (widget.arguments?.total ?? 0) + 0.011) {
      if (mounted) setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.checkout_total_changed,
            style: TextStyle(color: Theme.of(context).colorScheme.onError),
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }

    final userState = context.read<UserBloc>().state;
    final user = userState.user;

    if (user == null) {
      if (mounted) setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.payment_user_session_lost,
          ),
        ),
      );
      return;
    }

    final barId = result.barId ?? _cachedBarId;
    if (barId == null) {
      setState(() => _isProcessing = false);
      return;
    }

    String? documentNumber;
    if (user.documents.isNotEmpty) {
      final doc = user.documents.firstWhere(
        (d) => d.type == DocumentType.cpf,
        orElse: () => user.documents.first,
      );
      documentNumber = doc.number;
    }

    if (documentNumber == null) {
      if (mounted) setState(() => _isProcessing = false);
      _showCpfPrompt(context, user);
      return;
    }

    if (mounted) setState(() => _isProcessing = true);

    final customerInfo = CustomerInfo(
      name: user.displayName ?? '',
      email: user.email ?? '',
      document: documentNumber,
      phone: user.phoneNumber,
    );

    if (charge == null) {
      if (mounted) setState(() => _isProcessing = false);
      return;
    }
    final paymentType = charge.selectedId == '__pix__'
        ? PaymentType.pix
        : PaymentType.credit;

    unawaited(_sendPayment(result, barId, customerInfo, paymentType, charge));
  }

  Future<void> _sendPayment(
    CheckoutResult result,
    int barId,
    CustomerInfo customerInfo,
    PaymentType paymentType,
    _ChargeSelection charge,
  ) async {
    String? debugCardToken;
    final selectedId = charge.selectedId;
    final mpCard = paymentType == PaymentType.credit ? charge.card : null;
    if (mpCard == null &&
        paymentType == PaymentType.credit &&
        !charge.mercadoPago &&
        _debugTestCardFor(selectedId)) {
      debugCardToken = _debugCardToken ??= await _debugTestCardToken();
      if (!mounted) return;
      if (debugCardToken == null) {
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.payment_card_token_failed,
            ),
          ),
        );
        return;
      }
    }

    final attemptKey = _paymentAttemptKey ??=
        result.paymentAttemptKey ?? IdempotencyKey.forPayment(result.orderId);
    // Keep the key with the checkout result so Back + Resume reuses it while
    // the attempt is unresolved (a definitive failure rotates it below).
    result.paymentAttemptKey = attemptKey;

    final request = PaymentRequest(
      orderId: result.orderId,
      barId: barId,
      amount: result.total,
      idempotencyKey: attemptKey,
      paymentType: paymentType,
      paymentMethodId:
          debugCardToken == null &&
              paymentType == PaymentType.credit &&
              selectedId != null &&
              !selectedId.startsWith('__')
          ? int.tryParse(selectedId)
          : null,
      cardToken: mpCard?.token ?? debugCardToken,
      providerMethodId: mpCard?.paymentMethodId,
      issuerId: mpCard?.issuerId,
      customerInfo: customerInfo,
      provider: selectedId?.contains('apple') == true
          ? 'apple_pay'
          : (selectedId?.contains('google') == true ? 'google_pay' : null),
    );

    _debugLogPayload(request);
    _pollingPaymentId = null;
    if (paymentType == PaymentType.pix) {
      context.read<PaymentBloc>().add(InitiatePixPayment(request));
    } else {
      context.read<PaymentBloc>().add(ProcessPayment(request));
    }
  }

  void _listenToCartState(BuildContext context, CartState state) {
    if (state is CartLoaded) unawaited(_loadPaymentConfig());
    // Only charge for a checkout this page asked for: the cart also reports a
    // pending order it finds while syncing, and that must not start a charge.
    if (state is CheckoutSuccess && _charge != null) {
      _initiatePaymentProcess(context, state.result);
    }
    if (state is CartError) {
      _charge = null;
      if (mounted) setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.totalChanged
                ? AppLocalizations.of(context)!.checkout_total_changed
                : state.message,
          ),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  /// Polls a pending charge: a card for ~90 seconds, a Pix until [expiresAt]
  /// (every 3 seconds at first, then every 12).
  void _startPixPolling(String paymentId, int orderId, {DateTime? expiresAt}) {
    _pixPollTimer?.cancel();
    _pixPollCount = 0;
    _pollingPaymentId = paymentId;

    _currentPixOrderId = orderId;

    _pixPollTimer = Timer.periodic(_pollInterval, (timer) {
      _pixPollCount++;
      final timedOut = expiresAt == null
          ? _pixPollCount > _quickPolls
          : !DateTime.now().isBefore(expiresAt);
      if (timedOut) {
        _stopWaitingForPayment();
        return;
      }
      if (_pixPollCount > _quickPolls && _pixPollCount % 4 != 0) return;
      if (mounted) {
        context.read<PaymentBloc>().add(CheckPaymentStatus(paymentId));
      }
    });
  }

  /// Gives up on a pending charge. A card still in review, or a charge whose last
  /// checks failed, may go through later, so the customer is not told to simply
  /// pay again. Only an expired Pix is safe to retry.
  void _stopWaitingForPayment() {
    _pixPollTimer?.cancel();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final bloc = context.read<PaymentBloc>();
    final unconfirmed =
        _currentPixPayment == null || bloc.state.failedStatusChecks > 0;
    if (_pixModalOpen) {
      Navigator.of(context, rootNavigator: true).pop(PixPaymentResult.timeout);
    }
    _currentPixPayment = null;
    setState(() => _isProcessing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          unconfirmed ? l10n.payment_unconfirmed : l10n.payment_pix_timeout,
        ),
        backgroundColor: Colors.orange,
      ),
    );
    bloc.add(const ClearPixPayment());
  }

  void _listenToPaymentState(BuildContext context, PaymentState state) {
    if (state.failedStatusChecks >= _maxFailedChecks &&
        _pixPollTimer?.isActive == true) {
      _stopWaitingForPayment();
      return;
    }
    final transaction = state.currentTransaction;
    final expectedOrder = _checkoutResult?.orderId ?? _currentPixOrderId;
    final matches =
        expectedOrder != null &&
        (transaction?.orderId == expectedOrder ||
            (_pollingPaymentId != null &&
                transaction?.externalId == _pollingPaymentId));
    if (transaction?.isApproved == true && matches) {
      _pixPollTimer?.cancel();
      if (_pixModalOpen) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).pop(PixPaymentResult.approved);
      }
      _currentPixPayment = null;
      setState(() => _isProcessing = false);
      context.read<PaymentBloc>().add(const ClearPixPayment());
      context.read<CartBloc>().add(cart_event.ClearCart());
      AppRoute.goOrder(context, expectedOrder);
      return;
    }
    if (transaction?.isFailed == true && matches) {
      _paymentAttemptKey = IdempotencyKey.forPayment(expectedOrder);
      _checkoutResult?.paymentAttemptKey = _paymentAttemptKey;
      _debugCardToken = null;
      _clearMercadoPagoCard();
      _pixPollTimer?.cancel();
      if (_pixModalOpen) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).pop(PixPaymentResult.cancelled);
      }
      _currentPixPayment = null;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            transaction?.failureReason ??
                AppLocalizations.of(context)!.payment_failed,
          ),
        ),
      );
      return;
    }
    if (transaction != null &&
        matches &&
        !state.isProcessing &&
        _currentPixPayment == null) {
      setState(() => _isProcessing = false);
      if (transaction.externalId != null &&
          transaction.externalId != _pollingPaymentId &&
          _pixPollTimer?.isActive != true) {
        _startPixPolling(transaction.externalId!, expectedOrder);
      }
    }
    if (state.pixPayment != null &&
        _currentPixPayment == null &&
        !_pixModalOpen) {
      _currentPixPayment = state.pixPayment;
      _currentPixOrderId =
          state.pixPayment!.orderId ?? _checkoutResult?.orderId;
      _startPixPolling(
        state.pixPayment!.paymentId,
        _currentPixOrderId ?? 0,
        expiresAt: state.pixPayment!.expiresAt,
      );
      _pixModalOpen = true;
      final paymentId = state.pixPayment!.paymentId;
      PixPaymentModal.show(
        context,
        state.pixPayment!,
        onSimulatePayment: kDebugMode
            ? () => _simulatePixPayment(paymentId)
            : null,
      ).then((result) {
        _pixModalOpen = false;
        if (!mounted) return;
        // Closed unpaid: the next tap may pay another way, so it needs its own
        // key. The backend resumes this Pix if Pix is chosen again.
        final orderId = _checkoutResult?.orderId;
        if (result != PixPaymentResult.approved && orderId != null) {
          _paymentAttemptKey = IdempotencyKey.forPayment(orderId);
          _checkoutResult?.paymentAttemptKey = _paymentAttemptKey;
        }
        _pixPollTimer?.cancel();
        _currentPixPayment = null;
        setState(() => _isProcessing = false);
        if (context.mounted) {
          context.read<PaymentBloc>().add(const ClearPixPayment());
        }
      });
      return;
    }
    if (state.error != null) {
      if (kDebugMode) {
        debugPrint(
          '[checkout] payment error status=${state.paymentFailureStatus} '
          'message=${state.error}',
        );
      }
      if (const {400, 402, 422}.contains(state.paymentFailureStatus) &&
          expectedOrder != null) {
        _paymentAttemptKey = IdempotencyKey.forPayment(expectedOrder);
        _checkoutResult?.paymentAttemptKey = _paymentAttemptKey;
        _debugCardToken = null;
        _clearMercadoPagoCard();
      }
      _pixPollTimer?.cancel();
      if (_pixModalOpen) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).pop(PixPaymentResult.cancelled);
      }
      _currentPixPayment = null;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(state.error!), backgroundColor: Colors.red),
      );
    }
  }

  /// Development only: asks the backend to approve the open Pix charge.
  Future<void> _simulatePixPayment(String paymentId) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context)!;
    final result = await getItInjector<PaymentUsecase>()
        .simulatePaymentApproval(paymentId);
    if (!mounted) return;
    result.fold(
      (failure) => messenger.showSnackBar(
        SnackBar(
          content: Text(
            failure.errorMessage.isEmpty
                ? l10n.payment_failed
                : failure.errorMessage,
          ),
        ),
      ),
      (_) => context.read<PaymentBloc>().add(CheckPaymentStatus(paymentId)),
    );
  }

  @override
  void dispose() {
    _pixPollTimer?.cancel();
    super.dispose();
  }

  void _showCpfPrompt(BuildContext context, UserModel user) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final controller = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (modalContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(modalContext).viewInsets.bottom,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: isDark ? barzDark : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          ),
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppLocalizations.of(context)!.checkout_cpf_title,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                AppLocalizations.of(context)!.checkout_cpf_subtitle,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 16,
                  color: isDark ? Colors.grey[400] : Colors.grey[600],
                ),
              ),
              const SizedBox(height: 32),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                autofocus: true,
                style: GoogleFonts.spaceGrotesk(
                  color: isDark ? Colors.white : Colors.black,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
                decoration: InputDecoration(
                  labelText: AppLocalizations.of(context)!.checkout_cpf_label,
                  hintText: AppLocalizations.of(context)!.checkout_cpf_hint,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: ElevatedButton(
                  onPressed: () {
                    final number = controller.text.trim();
                    if (number.isNotEmpty) {
                      context.read<UserBloc>().add(
                        UserEvent.addDocument(
                          UserDocument(type: DocumentType.cpf, number: number),
                        ),
                      );
                      Navigator.pop(modalContext);
                      // After saving, we wait for the update in the listener
                      setState(() => _isWaitingForDocument = true);
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: barzGold,
                    foregroundColor: barzDark,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 0,
                  ),
                  child: Text(
                    AppLocalizations.of(context)!.checkout_save_continue,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

/// The payment method chosen when Pay was tapped (see `_charge`).
class _ChargeSelection {
  final String? selectedId;
  final bool mercadoPago;

  /// The one-use Mercado Pago token for a card at a Mercado Pago venue.
  final MercadoPagoCardToken? card;

  const _ChargeSelection({
    required this.selectedId,
    required this.mercadoPago,
    this.card,
  });
}

class _CircleIconButton extends StatelessWidget {
  final VoidCallback onPressed;
  final IconData icon;
  final bool isDark;
  final Color? iconColor;

  const _CircleIconButton({
    required this.onPressed,
    required this.icon,
    required this.isDark,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.dobarColors;
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          shape: BoxShape.circle,
          border: Border.all(color: colors.surface.withValues(alpha: 0.1)),
        ),
        child: Icon(
          icon,
          color: iconColor ?? (isDark ? Colors.white : Colors.black),
          size: 20,
        ),
      ),
    );
  }
}
