import 'package:flutter_bloc/flutter_bloc.dart';
import '../../domain/models/business_plans.dart';
import '../../domain/repositories/business_plans_repository.dart';

class BusinessPlansState {
  final BusinessPlans? plans;
  final bool busy;
  final PlanFailure? failure;

  const BusinessPlansState({this.plans, this.busy = false, this.failure});
}

class BusinessPlansCubit extends Cubit<BusinessPlansState> {
  final BusinessPlansRepository _repository;
  final int barId;

  BusinessPlansCubit(this._repository, this.barId)
    : super(const BusinessPlansState());

  Future<void> refresh() async {
    if (isClosed || state.busy) return;
    emit(BusinessPlansState(plans: state.plans, busy: true));
    try {
      final plans = await _repository.load(barId);
      if (!isClosed) emit(BusinessPlansState(plans: plans));
    } catch (error) {
      _failed(error);
    }
  }

  Future<void> createHighlight(String category) async {
    final plans = state.plans;
    if (isClosed || state.busy || plans == null || !plans.isPro) return;
    emit(BusinessPlansState(plans: plans, busy: true));
    try {
      await _repository.createHighlight(barId, category);
    } catch (error) {
      _failed(error, plans);
      return;
    }
    // The highlight exists now, so a failed reload must not offer it again.
    try {
      final updated = await _repository.load(barId);
      if (!isClosed) emit(BusinessPlansState(plans: updated));
    } catch (error) {
      _failed(error);
    }
  }

  Future<Uri?> checkout(PlanOffer offer) async {
    final plans = state.plans;
    if (isClosed || state.busy || plans == null || !plans.canPurchase(offer)) {
      return null;
    }
    emit(BusinessPlansState(plans: plans, busy: true));
    try {
      final url = await _repository.checkout(barId, offer);
      if (isClosed) return null;
      emit(const BusinessPlansState());
      return url;
    } catch (error) {
      _failed(error);
      return null;
    }
  }

  void _failed(Object error, [BusinessPlans? plans]) {
    if (!isClosed) {
      emit(
        BusinessPlansState(
          plans: plans,
          failure: error is PlanFailure ? error : PlanFailure.unavailable,
        ),
      );
    }
  }
}
