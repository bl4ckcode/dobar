import 'package:web/web.dart' as web;

const _key = 'plan_checkout_venue';

String? readPlanVenue() => web.window.sessionStorage.getItem(_key);

void writePlanVenue(String? venue) {
  if (venue == null) {
    web.window.sessionStorage.removeItem(_key);
  } else {
    web.window.sessionStorage.setItem(_key, venue);
  }
}
