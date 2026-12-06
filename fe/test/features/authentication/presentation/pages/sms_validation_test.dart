import '../../../../support/journey_golden.dart';

import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/authentication/domain/usecases/login_usecase.dart';
import 'package:barz/features/authentication/presentation/bloc/login_bloc.dart';
import 'package:barz/features/authentication/presentation/pages/login_sms_validation_page.dart';
import 'package:barz/features/authentication/presentation/widgets/login_gold_button.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pinput/pinput.dart';

class _LoginUsecase extends Mock implements LoginUsecase {}

class _FirebaseAuth extends Mock implements FirebaseAuth {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sms_autofill');
  late LoginBloc bloc;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    bloc = LoginBloc(
      loginUseCase: _LoginUsecase(),
      firebaseAuth: _FirebaseAuth(),
    );
  });
  tearDown(() async {
    await bloc.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  testWidgets('C01-AC01: incomplete SMS code cannot be submitted', (
    tester,
  ) async {
    await prepareJourneyGolden(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: getBarzLightTheme(),
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LoginValidatePhoneNumberPage(
          verificationId: 'verification',
          phoneNumber: '+5531999999999',
          loginBloc: bloc,
        ),
      ),
    );
    await tester.pump();
    await expectJourneyGolden(tester, find.byType(Scaffold), 'sms_empty_light');
    expect(find.text('Confirme seu número de telefone'), findsOneWidget);
    expect(
      tester.widget<LoginGoldButton>(find.byType(LoginGoldButton)).enabled,
      isFalse,
    );
    await tester.enterText(find.byType(Pinput), '12345');
    await tester.pump();
    expect(
      tester.widget<LoginGoldButton>(find.byType(LoginGoldButton)).enabled,
      isFalse,
    );
  });
}
