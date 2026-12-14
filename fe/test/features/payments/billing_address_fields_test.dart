import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/features/payments/domain/models/billing_address.dart';
import 'package:barz/features/payments/presentation/widgets/billing_address_fields.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'C08-AC06: reports an address only when required fields are valid',
    (tester) async {
      BillingAddress? latest;
      final draft = BillingAddressDraft();
      addTearDown(draft.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: const [dobarLightColors]),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: BillingAddressFields(
                draft: draft,
                onChanged: (v) => latest = v,
              ),
            ),
          ),
        ),
      );

      Future<void> type(String key, String value) async {
        await tester.enterText(find.byKey(ValueKey(key)), value);
        await tester.pump();
      }

      await type('billing_zip', '30160011');
      await type('billing_street', 'Rua da Bahia');
      await type('billing_number', '100');
      await type('billing_neighborhood', 'Centro');
      await type('billing_city', 'Belo Horizonte');
      expect(latest, isNull, reason: 'state is still missing');

      await type('billing_state', 'mg');
      expect(latest, isNotNull);
      expect(latest!.state, 'MG');
      expect(latest!.complement, isNull);

      await type('billing_zip', '123');
      expect(latest, isNull, reason: 'invalid CEP clears the address');
    },
  );

  testWidgets('C08-AC06: an incomplete draft survives leaving and returning', (
    tester,
  ) async {
    final draft = BillingAddressDraft();
    addTearDown(draft.dispose);
    Widget host({required bool show}) => MaterialApp(
      theme: ThemeData(extensions: const [dobarLightColors]),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: show
              ? BillingAddressFields(draft: draft, onChanged: (_) {})
              : const SizedBox(),
        ),
      ),
    );

    await tester.pumpWidget(host(show: true));
    await tester.enterText(
      find.byKey(const ValueKey('billing_zip')),
      '30160011',
    );
    await tester.enterText(
      find.byKey(const ValueKey('billing_street')),
      'Rua da Bahia',
    );
    await tester.pumpWidget(host(show: false));
    await tester.pumpWidget(host(show: true));

    expect(find.text('30160011'), findsOneWidget);
    expect(find.text('Rua da Bahia'), findsOneWidget);
  });

  testWidgets('C08-AC06: inputs enforce the backend length limits', (
    tester,
  ) async {
    final draft = BillingAddressDraft();
    addTearDown(draft.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [dobarLightColors]),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: BillingAddressFields(draft: draft, onChanged: (_) {}),
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('billing_street')),
      'a' * 200,
    );
    expect(draft.street.text.length, BillingAddress.maxStreet);
  });
}
