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
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: BillingAddressFields(
                isDark: false,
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
}
