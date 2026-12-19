import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:barz/features/bars/domain/usecases/bar_usecase.dart';
import 'package:barz/features/bars/domain/repositories/abstract_bar_repository.dart';
import 'package:barz/features/location/domain/usecases/location_usecase.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/features/checkin/domain/repositories/checkin_repository.dart';
import 'package:barz/features/bars/domain/models/bar_model.dart';
import 'package:barz/features/venues/domain/venue_list_item.dart';
import 'package:barz/features/venues/domain/venue_repository.dart';
import 'checkin_event.dart';
import 'checkin_state.dart';

class CheckinBloc extends Bloc<CheckinEvent, CheckinState> {
  static const _pageSize = 10;
  final BarUsecase barUsecase;
  final VenueRepository venues;
  VenueQuery? _nearbyQuery;
  final AbstractBarRepository bars;
  final CheckinRepository repository;
  final LocationUsecase location;
  final SessionBloc session;
  late final StreamSubscription<SessionState> sessionSubscription;
  int? _userId;
  // Bumped on reset and checkout so a late location response is discarded.
  int _generation = 0;

  CheckinBloc({
    required this.barUsecase,
    required this.venues,
    required this.bars,
    required this.repository,
    required this.location,
    required this.session,
  }) : super(const CheckinState()) {
    _userId = session.state.currentSession?.user.id;
    sessionSubscription = session.stream.listen((sessionState) {
      final userId = sessionState.currentSession?.user.id;
      if (userId != _userId) {
        _userId = userId;
        _generation++;
        add(const ResetCheckin());
      }
    });
    on<LoadActiveCheckin>((event, emit) async {
      await _refresh(emit);
    });
    on<RefreshCheckin>((event, emit) async {
      final result = await _refresh(emit, barId: event.barId);
      event.completion.complete(result);
    });
    on<StartQrScan>(
      (event, emit) =>
          emit(state.copyWith(step: CheckinStep.scanning, clearError: true)),
    );
    on<QrCodeScanned>(_onQrCodeScanned);
    on<FindNearbyBars>(_onFindNearbyBars);
    on<LoadMoreNearbyBars>((event, emit) async {
      final query = _nearbyQuery;
      if (query == null ||
          state.step != CheckinStep.nearbyBars ||
          state.loadingNearbyPage ||
          !state.hasMoreNearbyBars) {
        return;
      }
      await _loadNearbyPage(query, emit);
    });
    on<SelectBar>(_onSelectBar);
    on<CancelCheckinSelection>((event, emit) {
      emit(
        CheckinState(
          step: state.nearbyBars.isEmpty
              ? CheckinStep.initial
              : CheckinStep.nearbyBars,
          nearbyBars: state.nearbyBars,
          hasMoreNearbyBars: state.hasMoreNearbyBars,
          activeCheckin: state.activeCheckin,
        ),
      );
    });
    on<SetTableNumber>(
      (event, emit) => emit(state.copyWith(tableNumber: event.tableNumber)),
    );
    on<ConfirmCheckin>(_onConfirmCheckin);
    on<UpdateCheckinLocation>((event, emit) async {
      final generation = _generation;
      try {
        final updated = await repository.updateLocation(event.tableNumber);
        if (generation != _generation) {
          // Session reset or checkout while pending: drop the stale response.
          if (!event.completion.isCompleted) {
            event.completion.complete(null);
          }
          return;
        }
        emit(state.copyWith(activeCheckin: updated, clearError: true));
        event.completion.complete(null);
      } on CheckinException catch (error) {
        if (!event.completion.isCompleted) {
          event.completion.complete(error.code);
        }
      }
    });
    on<Checkout>((event, emit) async {
      _generation++;
      try {
        await repository.end();
        emit(const CheckinState());
      } on CheckinException catch (error) {
        emit(state.copyWith(error: error.code));
      }
    });
    on<ClearCheckinError>(
      (event, emit) => emit(state.copyWith(clearError: true)),
    );
    on<ResetCheckin>((event, emit) {
      _nearbyQuery = null;
      _generation++;
      emit(
        CheckinState(
          activeCheckin: event.keepActiveCheckin ? state.activeCheckin : null,
        ),
      );
    });
  }

  Future<String?> updateLocation(String tableNumber) {
    final completion = Completer<String?>();
    add(UpdateCheckinLocation(tableNumber, completion));
    return completion.future;
  }

  Future<bool> refresh({int? barId}) {
    final completion = Completer<bool>();
    add(RefreshCheckin(barId, completion));
    return completion.future;
  }

  Future<bool> _refresh(Emitter<CheckinState> emit, {int? barId}) async {
    final userId = session.state.currentSession?.user.id;
    if (userId == null) {
      emit(const CheckinState());
      return false;
    }
    try {
      final active = await repository.getActive();
      if (session.state.currentSession?.user.id != userId || isClosed) {
        return false;
      }
      final valid =
          active != null && active.userId == userId && active.isActive;
      emit(
        state.copyWith(
          activeCheckin: valid ? active : null,
          clearActiveCheckin: !valid,
          clearError: true,
        ),
      );
      return valid && (barId == null || active.barId == barId);
    } on CheckinException catch (error) {
      if (!isClosed) {
        emit(state.copyWith(clearActiveCheckin: true, error: error.code));
      }
      return false;
    }
  }

  Future<void> _onQrCodeScanned(
    QrCodeScanned event,
    Emitter<CheckinState> emit,
  ) async {
    try {
      final scan = QrScanResult.fromQrCode(event.qrCode);
      final result = await barUsecase.getBar(scan.barId);
      result.fold(
        (failure) => emit(state.copyWith(error: 'CHECKIN_INVALID_QR')),
        (bar) {
          emit(
            CheckinState(
              selectedBar: bar,
              tableNumber: scan.tableNumber,
              scanResult: scan,
              step: CheckinStep.confirmCheckin,
            ),
          );
          add(SelectBar(bar));
        },
      );
    } on FormatException {
      emit(state.copyWith(error: 'CHECKIN_INVALID_QR'));
    }
  }

  Future<void> _onFindNearbyBars(
    FindNearbyBars event,
    Emitter<CheckinState> emit,
  ) async {
    final firstPage = event.firstPage.take(_pageSize).toList();
    final query = VenueQuery(
      latitude: event.latitude,
      longitude: event.longitude,
      maxDistanceKm: 50,
      offset: firstPage.length,
      // Look ahead one row because pagination headers can be hidden by CORS.
      limit: _pageSize + 1,
    );
    _nearbyQuery = query;
    emit(
      CheckinState(
        activeCheckin: state.activeCheckin,
        step: CheckinStep.nearbyBars,
        nearbyBars: firstPage,
        hasMoreNearbyBars: firstPage.isEmpty || firstPage.length == _pageSize,
      ),
    );
    if (firstPage.isEmpty) await _loadNearbyPage(query, emit);
  }

  Future<void> _loadNearbyPage(
    VenueQuery query,
    Emitter<CheckinState> emit,
  ) async {
    emit(state.copyWith(loadingNearbyPage: true, clearError: true));
    try {
      final page = await venues.fetch(query);
      if (!identical(_nearbyQuery, query) ||
          state.step != CheckinStep.nearbyBars) {
        return;
      }
      final seen = state.nearbyBars.map((bar) => bar.id).toSet();
      final rows = page.items.take(_pageSize).toList();
      final bars = rows
          .where((row) => seen.add(row.id))
          .map(
            (row) => BarModel(
              id: row.id,
              name: row.name,
              address: row.address,
              imageUrl: row.imageUrl,
              phoneNumber: '',
              email: '',
              approximateLocation: row.distanceMeters,
            ),
          )
          .toList();
      _nearbyQuery = query.copyWith(offset: query.offset + rows.length);
      emit(
        state.copyWith(
          nearbyBars: [...state.nearbyBars, ...bars],
          loadingNearbyPage: false,
          hasMoreNearbyBars: page.items.length > _pageSize && bars.isNotEmpty,
        ),
      );
    } on Exception {
      if (identical(_nearbyQuery, query) &&
          state.step == CheckinStep.nearbyBars) {
        emit(state.copyWith(loadingNearbyPage: false, error: 'NETWORK_ERROR'));
      }
    }
  }

  Future<void> _onSelectBar(SelectBar event, Emitter<CheckinState> emit) async {
    if (state.loadingNearbyPage) _nearbyQuery = _nearbyQuery?.copyWith();
    final sameBar = state.selectedBar?.id == event.bar.id;
    emit(
      CheckinState(
        selectedBar: event.bar,
        tableNumber: sameBar ? state.tableNumber : null,
        scanResult: sameBar ? state.scanResult : null,
        nearbyBars: state.nearbyBars,
        hasMoreNearbyBars: state.hasMoreNearbyBars,
        step: CheckinStep.confirmCheckin,
        isLoading: true,
      ),
    );
    final config = await bars.getLocationConfig(event.bar.id);
    config.fold(
      (failure) =>
          emit(state.copyWith(isLoading: false, error: 'NETWORK_ERROR')),
      (value) => emit(state.copyWith(isLoading: false, locationConfig: value)),
    );
  }

  Future<void> _onConfirmCheckin(
    ConfirmCheckin event,
    Emitter<CheckinState> emit,
  ) async {
    final bar = state.selectedBar;
    final userId = session.state.currentSession?.user.id;
    if (bar == null || userId == null) {
      emit(state.copyWith(error: 'UNAUTHORIZED'));
      return;
    }
    emit(state.copyWith(isLoading: true, clearError: true));
    try {
      var allowed = (await location.checkLocationPermission()).fold(
        (_) => false,
        (value) => value,
      );
      if (!allowed) {
        allowed = (await location.requestLocationPermission()).fold(
          (_) => false,
          (value) => value,
        );
      }
      if (!allowed) throw const CheckinException('CHECKIN_LOCATION_REQUIRED');
      final fix = (await location.getCurrentLocation()).fold(
        (_) => null,
        (value) => value,
      );
      if (fix == null) {
        throw const CheckinException('CHECKIN_LOCATION_REQUIRED');
      }
      final checkin = await repository.confirm(
        barId: bar.id,
        location: fix,
        tableNumber: state.tableNumber,
      );
      if (session.state.currentSession?.user.id != userId) return;
      emit(
        state.copyWith(
          isLoading: false,
          activeCheckin: checkin,
          step: CheckinStep.checkedIn,
        ),
      );
    } on CheckinException catch (error) {
      emit(state.copyWith(isLoading: false, error: error.code));
    }
  }

  @override
  Future<void> close() async {
    await sessionSubscription.cancel();
    return super.close();
  }
}
