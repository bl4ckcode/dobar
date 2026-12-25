import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:barz/features/payments/domain/models/payment_method.dart';
import 'package:barz/features/payments/domain/models/transaction.dart';
import 'package:barz/features/payments/domain/models/payment_model.dart';

part 'payment_state.freezed.dart';

@freezed
abstract class PaymentState with _$PaymentState {
  const factory PaymentState({
    @Default([]) List<PaymentMethod> paymentMethods,
    @Default([]) List<PaymentMethod> savedCards,
    @Default([]) List<Transaction> transactions,
    @Default(false) bool isLoading,
    @Default(false) bool isProcessing,
    String? error,
    int? paymentFailureStatus,

    /// Payment status checks that failed in a row; any answer resets it.
    @Default(0) int failedStatusChecks,
    Transaction? currentTransaction,
    PixPaymentResponse? pixPayment,
  }) = _PaymentState;
}
