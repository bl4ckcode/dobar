import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:barz/core/utils/injections.dart';
import 'data/checkout_payment_config_repository_impl.dart';
import 'data/venue_payment_account_repository_impl.dart';
import 'domain/checkout_payment_config.dart';
import 'domain/venue_payment_account.dart';
import 'presentation/venue_payment_account_cubit.dart';

/// Web: replace the current tab so Mercado Pago's redirect returns the owner
/// to the app. Mobile: the system browser; the card re-reads on resume.
Future<bool> openMercadoPagoAuthorization(Uri url) => launchUrl(
  url,
  mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
  webOnlyWindowName: '_self',
);

void initVenuePaymentsInjection() {
  getItInjector.registerLazySingleton<CheckoutPaymentConfigRepository>(
    () => CheckoutPaymentConfigRepositoryImpl(),
  );
  getItInjector.registerLazySingleton<VenuePaymentAccountRepository>(
    () => VenuePaymentAccountRepositoryImpl(),
  );
  getItInjector.registerFactoryParam<VenuePaymentAccountCubit, int, void>(
    (barId, _) => VenuePaymentAccountCubit(
      getItInjector<VenuePaymentAccountRepository>(),
      openMercadoPagoAuthorization,
      barId: barId,
    ),
  );
}
