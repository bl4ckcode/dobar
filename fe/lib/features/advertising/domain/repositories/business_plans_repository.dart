import '../models/business_plans.dart';

enum PlanFailure { forbidden, conflict, invalid, unavailable }

abstract interface class BusinessPlansRepository {
  Future<BusinessPlans> load(int barId);
  Future<Uri> checkout(int barId, PlanOffer offer);
  Future<void> createHighlight(int barId, String category);
}
