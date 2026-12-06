import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/payments/domain/models/payment_model.dart';
import 'package:barz/features/payments/presentation/widgets/pix_payment_modal.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  testWidgets('C09-AC02: Pix shows and copies provider payload', (
    tester,
  ) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'] as String;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    const payload = '000201-test-pix-payload';
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        theme: getBarzDarkTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PixPaymentModal(
            pixPayment: PixPaymentResponse(
              paymentId: 'test',
              qrCode: payload,
              copyPaste: payload,
              expiresAt: DateTime.now().add(const Duration(minutes: 10)),
              amount: 12.50,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text(payload), findsOneWidget);
    expect(find.text('R\$ 12.50'), findsOneWidget);
    await tester.tap(find.text('Copiar Código PIX'));
    await tester.pump();
    expect(copied, payload);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
