import '../../../support/journey_golden.dart';

import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/session/presentation/cubit/invitation_cubit.dart';
import 'package:barz/features/session/presentation/cubit/invitation_state.dart';
import 'package:barz/features/session/presentation/pages/staff_invitation_page.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _InvitationCubit extends Mock implements InvitationCubit {}

class _SessionBloc extends Mock implements SessionBloc {}

void main() {
  setUp(() {
    final session = _SessionBloc();
    when(() => session.state).thenReturn(const SessionState.initial());
    getItInjector.registerSingleton<SessionBloc>(session);
  });
  tearDown(() => getItInjector.reset());
  for (final entry in <(InvitationState, String)>[
    (
      const InvitationWrongAccount(code: 'code'),
      'Este convite foi enviado para outra conta.',
    ),
    (const InvitationExpired(code: 'code'), 'Este convite expirou.'),
    (const InvitationRevoked(code: 'code'), 'Este convite foi cancelado.'),
  ]) {
    testWidgets('B08: displays ${entry.$1.runtimeType} safely', (tester) async {
      await prepareJourneyGolden(tester, size: const Size(1000, 800));
      final cubit = _InvitationCubit();
      when(() => cubit.state).thenReturn(entry.$1);
      when(
        () => cubit.stream,
      ).thenAnswer((_) => const Stream<InvitationState>.empty());
      await tester.pumpWidget(
        BlocProvider<InvitationCubit>.value(
          value: cubit,
          child: MaterialApp(
            locale: const Locale('pt'),
            theme: getBarzLightTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const StaffInvitationView(),
          ),
        ),
      );
      await tester.pump();
      await expectJourneyGolden(
        tester,
        find.byType(Scaffold),
        'invitation_${entry.$1.runtimeType}_light',
      );
      expect(find.text(entry.$2), findsOneWidget);
      expect(find.text('Bar Teste'), findsNothing);
    });
  }
}
