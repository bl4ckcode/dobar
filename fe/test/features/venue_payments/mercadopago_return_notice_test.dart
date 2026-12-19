// M01: returning from Mercado Pago reselects the venue that started the connection.
import 'package:barz/features/venue_payments/presentation/mercadopago_return_notice.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<int>> pump(WidgetTester tester, {int? barId}) async {
    final selected = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MercadoPagoReturnNotice(
            result: 'connected',
            reason: null,
            barId: barId,
            onVenue: selected.add,
            cleanPath: '/business/settings',
            child: const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pump();
    return selected;
  }

  testWidgets('selects the venue named by the return URL', (tester) async {
    expect(await pump(tester, barId: 17), [17]);
  });

  testWidgets('keeps the current venue when the URL names none', (
    tester,
  ) async {
    expect(await pump(tester), isEmpty);
  });
}
