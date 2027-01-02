import 'package:web/web.dart' as web;

const _key = 'plan_checkout_venue';
const _resumeKey = 'plan_checkout_resume';

String? readPlanVenue() => web.window.sessionStorage.getItem(_key);

void writePlanVenue(String? venue) {
  if (venue == null) {
    web.window.sessionStorage.removeItem(_key);
  } else {
    web.window.sessionStorage.setItem(_key, venue);
  }
}

bool readPlanResume() => web.window.sessionStorage.getItem(_resumeKey) != null;

void writePlanResume(bool resume) {
  if (resume) {
    web.window.sessionStorage.setItem(_resumeKey, '1');
  } else {
    web.window.sessionStorage.removeItem(_resumeKey);
  }
}
