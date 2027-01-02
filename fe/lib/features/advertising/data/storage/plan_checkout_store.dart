import 'plan_checkout_storage.dart'
    if (dart.library.js_interop) 'plan_checkout_storage_web.dart'
    as storage;

class PlanCheckoutStore {
  static final instance = PlanCheckoutStore();

  bool get resumeAfterLogin => storage.readPlanResume();

  set resumeAfterLogin(bool value) => storage.writePlanResume(value);

  int? get venueId => int.tryParse(storage.readPlanVenue() ?? '');

  void save(int barId) => storage.writePlanVenue('$barId');

  void clear() {
    resumeAfterLogin = false;
    storage.writePlanVenue(null);
  }
}
