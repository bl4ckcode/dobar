import '../../support/journey_golden.dart';

import 'package:barz/features/location/presentation/bloc/location_cubit.dart';
import 'package:barz/features/location/presentation/bloc/location_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_event.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_state.dart';
import 'package:barz/features/checkin/presentation/pages/checkin_page.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _CheckinBloc extends Mock implements CheckinBloc {}

class _LocationCubit extends Mock implements LocationCubit {}

void main() {
  testWidgets('C05: initial check-in page displays localized entry', (
    tester,
  ) async {
    final bloc = _CheckinBloc();
    final location = _LocationCubit();
    when(() => location.state).thenReturn(const LocationState());
    when(
      () => location.stream,
    ).thenAnswer((_) => const Stream<LocationState>.empty());
    when(() => bloc.state).thenReturn(const CheckinState());
    when(
      () => bloc.stream,
    ).thenAnswer((_) => const Stream<CheckinState>.empty());
    registerFallbackValue(const LoadActiveCheckin());
    when(() => bloc.add(any())).thenReturn(null);
    getItInjector.registerSingleton<CheckinBloc>(bloc);
    addTearDown(() => getItInjector.reset());
    await prepareJourneyGolden(tester, size: const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        theme: getBarzLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BlocProvider<LocationCubit>.value(
          value: location,
          child: const CheckinPage(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await expectJourneyGolden(
      tester,
      find.byType(Scaffold),
      'checkin_entry_light',
    );
    expect(find.byType(CheckinPage), findsOneWidget);
    expect(find.text('Check-in'), findsWidgets);
    final title = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('Check-in'),
    );
    expect(tester.getTopLeft(title).dx, 16, reason: 'left-aligned title');
    verify(() => bloc.add(const LoadActiveCheckin())).called(1);
  });
}
