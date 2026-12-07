# Journey test coverage

The existing Flutter CI job runs `test/core/` and `test/features/`, including the C01 SMS, C05 check-in, C09 Pix and B08 invitation widget tests. Run the focused checks locally with:

```sh
cd fe
flutter test test/features/authentication/presentation/pages/sms_validation_test.dart test/features/checkin/checkin_screen_test.dart test/features/checkin/checkin_session_test.dart test/features/location/debug_location_test.dart test/features/payments/pix_modal_widget_test.dart test/features/session/presentation/invitation_screen_test.dart test/features/session/presentation/cubit/invitation_cubit_test.dart
```

These tests use controlled dependencies and establish only their asserted UI/state behavior. CI also runs the B08 invitation storage test in Chrome. The journey specs link to the tests and describe the scope of their evidence. Full product E2E, provider sandbox and native-device runners remain unconfigured in the check registry. The local and CI tests below supply partial evidence.

From the repository root, run `python3 -m tools.agent_workflow verify --spec C09 --output .agent-workflow/reports/C09.json` after Flutter packages and localizations are prepared. Use C01, C05 or B08 for the other suites. The report includes the checkout fingerprint, check outcomes and a `partial_criteria` map describing what each Flutter suite exercises. Exit code 2 means the report is incomplete. A passed Flutter suite is evidence for its listed behavior only.

Debug builds use the fixed development location by default. For device permission/GPS testing use `--dart-define=DOBAR_DEBUG_LOCATION=false`; release builds always use the platform location. Dependency-injected location implementations can supply stale and boundary fixes for deterministic tests.


## Visual snapshots

The baselines cover phone login and disabled SMS, the check-in entry at 390 px, pending and expired Pix, and the wrong-account, expired and revoked invitation screens. Each uses Portuguese copy, fixed fixture data and a fixed viewport. The snapshots load the app's bundled typefaces and icon fonts with Google Fonts network fetching disabled.

From `fe`, compare using Flutter 3.47.1 on arm64 macOS 26:

```sh
flutter test --dart-define=DOBAR_GOLDENS=true \
  test/features/authentication/presentation/pages/login_page_test.dart \
  test/features/authentication/presentation/pages/sms_validation_test.dart \
  test/features/checkin/checkin_screen_test.dart \
  test/features/payments/pix_modal_widget_test.dart \
  test/features/session/presentation/invitation_screen_test.dart
```

Add `--update-goldens` to generate new baselines, then review the changed PNGs under each suite's `goldens/` directory. GitHub Actions provides a manually triggered **Flutter Journey Snapshots** comparison on the same Flutter version and macOS major version. Failed comparisons can upload images of the expected, actual and differing pixels.

The bundled [Inter](../assets/journey_fonts/inter-OFL.txt), [Oswald](../assets/journey_fonts/oswald-OFL.txt) [Space Grotesk](../assets/journey_fonts/spacegrotesk-OFL.txt) and [JetBrains Mono](../assets/journey_fonts/jetbrainsmono-OFL.txt) font files match the SHA-256 values in `google_fonts` 8.2.1 and retain their upstream licenses. JetBrains Mono is bundled in Regular and Light (`JetBrainsMono-Light.ttf`, SHA-256 `0623d0562debca9e5d97996af1de5e98f672a20f2ee6085cec86cd6a77ec3595`) because the check-in time display requests weight 300. Every font weight requested on a golden-captured screen needs a matching bundled file.

## Isolated backend journeys

Backend CI runs the standard test suite with a disposable PostgreSQL 16 service and uploads JUnit results. The PostgreSQL tests use separate schemas for customer check-in, invitation discovery and acceptance, and concurrent payment attempts. The SQLite-backed [HTTP smoke test](../../be/tests/test_checkout_payment_regressions.py) goes through check-in, deferred checkout, pending Pix and confirmed payment with one synthetic payment attempt and duplicate callback delivery. It uses the production FastAPI routes and a fake payment engine.

For local PostgreSQL runs, use a disposable database and set `CHECKIN_TEST_DATABASE_URL`, `ENTRY_TEST_DATABASE_URL` and `PAYMENT_TEST_DATABASE_URL` to its URL. From `be`, install the dependencies listed in the backend workflow and run:

```sh
python -m pytest --no-cov -q tests/test_customer_checkin.py \
  tests/test_pending_invitations.py tests/test_checkout_payment_regressions.py \
  tests/test_payment_postgres_concurrency.py
```

Full app-to-backend journeys still need a client driver and a controlled authentication environment. Pix provider creation, usable QR and provider-originated webhooks still need the Pagar.me test merchant.
