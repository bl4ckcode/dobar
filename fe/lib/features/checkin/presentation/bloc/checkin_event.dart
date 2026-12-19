import 'dart:async';
import 'package:equatable/equatable.dart';
import 'package:barz/features/bars/domain/models/bar_model.dart';

abstract class CheckinEvent extends Equatable {
  const CheckinEvent();

  @override
  List<Object?> get props => [];
}

/// Load active check-in on app start
class LoadActiveCheckin extends CheckinEvent {
  const LoadActiveCheckin();
}

/// Start QR code scanner
class StartQrScan extends CheckinEvent {
  const StartQrScan();
}

/// QR code scanned successfully
class QrCodeScanned extends CheckinEvent {
  final String qrCode;
  const QrCodeScanned(this.qrCode);

  @override
  List<Object?> get props => [qrCode];
}

/// Find nearby bars using geolocation
class FindNearbyBars extends CheckinEvent {
  final double latitude;
  final double longitude;
  final List<BarModel> firstPage;
  const FindNearbyBars({
    required this.latitude,
    required this.longitude,
    this.firstPage = const [],
  });

  @override
  List<Object?> get props => [latitude, longitude, firstPage];
}

class LoadMoreNearbyBars extends CheckinEvent {
  const LoadMoreNearbyBars();
}

/// Select a bar for check-in
class SelectBar extends CheckinEvent {
  final BarModel bar;
  const SelectBar(this.bar);

  @override
  List<Object?> get props => [bar];
}

class CancelCheckinSelection extends CheckinEvent {
  const CancelCheckinSelection();
}

/// Set table number
class SetTableNumber extends CheckinEvent {
  final String tableNumber;
  const SetTableNumber(this.tableNumber);

  @override
  List<Object?> get props => [tableNumber];
}

/// Confirm check-in
class ConfirmCheckin extends CheckinEvent {
  const ConfirmCheckin();
}

/// Check out from current bar
class Checkout extends CheckinEvent {
  const Checkout();
}

/// Clear error
class ClearCheckinError extends CheckinEvent {
  const ClearCheckinError();
}

/// Reset to initial state
class ResetCheckin extends CheckinEvent {
  final bool keepActiveCheckin;
  const ResetCheckin({this.keepActiveCheckin = false});

  @override
  List<Object?> get props => [keepActiveCheckin];
}

class RefreshCheckin extends CheckinEvent {
  final int? barId;
  final Completer<bool> completion;
  const RefreshCheckin(this.barId, this.completion);
}

/// Changes the table/spot of the active check-in. Completes with the error code
/// (null on success) so callers can react without listening to the state.
class UpdateCheckinLocation extends CheckinEvent {
  final String tableNumber;
  final Completer<String?> completion;
  const UpdateCheckinLocation(this.tableNumber, this.completion);
}
