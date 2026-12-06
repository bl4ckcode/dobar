# Journey test coverage

The existing Flutter CI job runs `test/core/` and `test/features/`, including the C01 SMS, C05 check-in, C09 Pix and B08 invitation widget tests. Run the focused checks locally with:

```sh
cd fe
flutter test test/features/authentication/presentation/pages/sms_validation_test.dart test/features/checkin/checkin_screen_test.dart test/features/checkin/checkin_session_test.dart test/features/location/debug_location_test.dart test/features/payments/pix_modal_widget_test.dart test/features/session/presentation/invitation_screen_test.dart test/features/session/presentation/cubit/invitation_cubit_test.dart
```

These tests use controlled dependencies and establish only their asserted UI/state behavior. Criterion-level limits are in the [MVP status](../../.specs/mvp-v0.1/STATUS.md) and the individual journey specs; the outstanding Pix expiry defect is in [C09 Pix checkout](../../.specs/mvp-v0.1/C09-pix-checkout.md). Golden baselines remain pending: production uses Google Fonts fetched at runtime, so baselines need reproducible bundled/licensed fonts and a pinned rendering environment. Product E2E, sandbox and native runners remain unconfigured and blocked in the check registry; neither widget tests nor CI success satisfy them.

Debug builds use the fixed development location by default. For device permission/GPS testing use `--dart-define=DOBAR_DEBUG_LOCATION=false`; release builds always use the platform location. Dependency-injected location implementations can supply stale and boundary fixes for deterministic tests.

