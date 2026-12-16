import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:barz/features/venue_payments/domain/venue_payment_account.dart';

enum VenuePaymentPhase { loading, ready, error }

/// What went wrong, for localized copy.
enum VenuePaymentIssue {
  loadFailed,
  connectFailed,
  disconnectFailed,
  forbidden,
}

class VenuePaymentAccountState {
  final VenuePaymentPhase phase;
  final VenuePaymentAccount? account;
  final bool busy;
  final VenuePaymentIssue? issue;

  const VenuePaymentAccountState({
    this.phase = VenuePaymentPhase.loading,
    this.account,
    this.busy = false,
    this.issue,
  });

  VenuePaymentAccountState copyWith({
    VenuePaymentPhase? phase,
    VenuePaymentAccount? account,
    bool? busy,
    VenuePaymentIssue? issue,
    bool clearIssue = false,
  }) => VenuePaymentAccountState(
    phase: phase ?? this.phase,
    account: account ?? this.account,
    busy: busy ?? this.busy,
    issue: clearIssue ? null : (issue ?? this.issue),
  );
}

/// Opens the Mercado Pago authorization page; returns false if it could not.
typedef OpenAuthorizationUrl = Future<bool> Function(Uri url);

class VenuePaymentAccountCubit extends Cubit<VenuePaymentAccountState> {
  final VenuePaymentAccountRepository _repository;
  final OpenAuthorizationUrl _open;
  final int barId;
  // Bumped by every operation; a load that finishes after a newer one is stale.
  int _generation = 0;

  VenuePaymentAccountCubit(this._repository, this._open, {required this.barId})
    : super(const VenuePaymentAccountState());

  VenuePaymentIssue _issueFor(
    VenuePaymentAccountException e,
    VenuePaymentIssue fallback,
  ) => e.status == 403 ? VenuePaymentIssue.forbidden : fallback;

  Future<void> load() async {
    final generation = ++_generation;
    emit(
      state.copyWith(
        phase: state.account == null ? VenuePaymentPhase.loading : null,
        clearIssue: true,
      ),
    );
    try {
      final account = await _repository.load(barId);
      if (!isClosed && generation == _generation) {
        emit(state.copyWith(phase: VenuePaymentPhase.ready, account: account));
      }
    } on VenuePaymentAccountException catch (e) {
      if (!isClosed && generation == _generation) {
        emit(
          state.copyWith(
            phase: state.account == null
                ? VenuePaymentPhase.error
                : VenuePaymentPhase.ready,
            issue: _issueFor(e, VenuePaymentIssue.loadFailed),
          ),
        );
      }
    }
  }

  /// Starts OAuth. The page navigates away (web) or the browser opens (mobile);
  /// the status is re-read when the owner comes back.
  Future<void> connect() async {
    if (state.busy) return;
    emit(state.copyWith(busy: true, clearIssue: true));
    try {
      final url = await _repository.startConnection(barId);
      bool opened;
      try {
        opened = await _open(url);
      } catch (_) {
        // url_launcher reports failure as `false` or a PlatformException.
        opened = false;
      }
      if (isClosed) return;
      emit(
        state.copyWith(
          busy: false,
          issue: opened ? null : VenuePaymentIssue.connectFailed,
          clearIssue: opened,
        ),
      );
    } on VenuePaymentAccountException catch (e) {
      if (!isClosed) {
        emit(
          state.copyWith(
            busy: false,
            issue: _issueFor(e, VenuePaymentIssue.connectFailed),
          ),
        );
      }
    }
  }

  Future<void> disconnect() async {
    if (state.busy) return;
    _generation++; // Invalidate loads still in flight.
    emit(state.copyWith(busy: true, clearIssue: true));
    try {
      final account = await _repository.disconnect(barId);
      if (!isClosed) emit(state.copyWith(busy: false, account: account));
    } on VenuePaymentAccountException catch (e) {
      if (!isClosed) {
        emit(
          state.copyWith(
            busy: false,
            issue: _issueFor(e, VenuePaymentIssue.disconnectFailed),
          ),
        );
      }
    }
  }
}
