import 'package:barz/core/network/error/failures.dart';
import 'package:barz/features/bars/domain/models/bar_model.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class VenueNamesCubit extends Cubit<Map<int, String>> {
  VenueNamesCubit(this._loadBar) : super(const {});

  final Future<Either<Failure, BarModel>> Function(int barId) _loadBar;
  final _pending = <int>{};

  Future<void> resolve(int barId) async {
    if (state.containsKey(barId) || !_pending.add(barId)) return;
    try {
      final result = await _loadBar(barId);
      if (isClosed) return;
      result.fold((_) {}, (bar) {
        if (bar.name.isNotEmpty) emit({...state, barId: bar.name});
      });
    } catch (_) {
      // Keep the unnamed venue fallback and allow a later retry.
    } finally {
      _pending.remove(barId);
    }
  }
}
